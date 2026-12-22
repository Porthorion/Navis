package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Pitch stage (BE-33, #1235): a windowed-sinc resampler that runs after Media3's Sonic, which now only
 * time-stretches at (speed/pitch, 1). Sonic's own rate step is a two-tap linear interpolator with no
 * low-pass filter: it dulls the treble and aliases (lock-pitch at 1.25 measured -23.6 dB multitone
 * noise+distortion, this stage -76 dB, the s16 floor).
 *
 * <p>Output frame n reads the input at position {@code n * ratio} (ratio {@code > 1} plays higher and
 * shorter). The linear-phase kernel is Kaiser (beta 8.6), cutoff {@code 0.91 * 0.5 * min(1, 1/ratio)}
 * cycles per input frame, {@code 64 * max(1, ratio)} taps capped at 128 (so ratios above 2 keep the
 * cutoff but get a wider transition band: a weaker stopband for shifts over an octave, in exchange for a
 * bounded cost per output frame), 256 phases with linear interpolation between them. There is no group
 * delay: output position maps 1:1 to input position, so {@link #getMediaDuration} is
 * {@code playout * ratio} in steady state (plus the held-back tail, see below). Output is rounded and
 * clamped to s16, never dithered, like {@link NavisEqualizerProcessor}. PCM_FLOAT input (#1428) runs the
 * same kernel in s16 units ({@code x * 32768}, exact) and leaves as {@code y / 32768}, unrounded and not
 * clamped (the equalizer after it clamps at unity), so the encoding in is the encoding out. The tables are built in
 * {@code onFlush} (never in {@code queueInput}) and kept per scale in a small LRU, so toggling between
 * recent ratios builds nothing.
 *
 * <p>Lifecycle (Media3 1.4.1, unchanged in 1.11.2; see the sink sequences in the tests):
 * <ul>
 *   <li>{@link #onConfigure} only returns the input format. The sink configures the next track's format
 *   before the old stream is drained, so nothing may be cleared or resized there.</li>
 *   <li>A parameter change reaches the pipeline as drain, {@link #setRatio}, {@code flush()} with no
 *   {@code configure()}; {@code AudioProcessingPipeline.flush()} rebuilds its active stages from
 *   {@link #isActive}. So {@link #isActive} reads the pending ratio and the stage never reports inactive
 *   merely because it is idle. At ratio 1 the pipeline skips the stage: speed-only and null playback stay
 *   byte-identical to stock Media3.</li>
 *   <li>The {@link #onFlush} that follows an end-of-stream drain carries the input history and the output
 *   phase (a gapless join or a parameter change is then sample-continuous). The flag is one-shot: a flush
 *   with no drain since (a seek, or the second flush after a queue end) clears, and so does a changed
 *   sample rate or channel count. The ratio and the tables are taken in the flush as well.
 *   {@link #dropCarry} (called from {@link NavisEqualizerProcessor#dropPendingStreams}, which
 *   {@link NavisAudioRenderer} runs on every seek or disable before the sink flushes) clears the flag: after
 *   a queue end the sink does not drain again, so drain + one flush is otherwise indistinguishable from a
 *   gapless join and a seek would splice the old tail onto the replayed audio.</li>
 *   <li>Output positions whose kernel needs frames not yet received are held back: at most
 *   {@code hw / ratio <= 32 / min(1, ratio)} frames (0.7 ms at ratio >= 1, 1.45 ms at 0.5, 7.3 ms at 0.1,
 *   44.1 kHz). At a carry they are produced once the next stream's input arrives, so the sink's position
 *   leads the audible audio by that tail until its next checkpoint (it does not accumulate). When the stage
 *   drops out of the pipeline after a drain (pitch back to 1, or at the end of the queue) the held-back
 *   tail is lost; it is not padded, which would duplicate audio at a carry.</li>
 *   <li>A fresh start (no carry) fills the history with the first input frame instead of zeros, so the
 *   first output frames do not dip.</li>
 *   <li>Playback thread only, except {@link #setRatio} / {@link #isActive} / {@link #getMediaDuration},
 *   which read a volatile. Tables are built in {@code onFlush}; {@code queueInput} only grows the output
 *   buffer like the equalizer does.</li>
 * </ul>
 */
final class NavisPitchResampler extends BaseAudioProcessor {
    private static final int PHASES = 256;
    private static final double CUTOFF = 0.91, BETA = 8.6;
    private static final int BASE_HALF_WIDTH = 32;
    // Media3 clamps pitch to 0.1..8; the kernel is capped at 2 * 64 taps (cost per output frame).
    private static final double MIN_RATIO = 0.1, MAX_RATIO = 8;
    private static final int MAX_HALF_WIDTH = 64;
    private static final int CACHED_KERNELS = 4;
    private static final int BLOCK = 4096;

    /** Polyphase table: row {@code p} holds the taps for a fractional position {@code p / PHASES}. */
    private static final class Kernel {
        final double scale; // max(1, ratio): the table is shared by every ratio <= 1
        final int halfWidth;
        final float[] table;

        Kernel(double scale) {
            this.scale = scale;
            halfWidth = Math.min(MAX_HALF_WIDTH, (int) Math.ceil(BASE_HALF_WIDTH * scale - 1e-9));
            int taps = 2 * halfWidth;
            table = new float[(PHASES + 1) * taps];
            double fc = 0.5 * CUTOFF / scale, norm = 1 / bessel0(BETA);
            double[] row = new double[taps];
            for (int p = 0; p <= PHASES; p++) {
                double sum = 0;
                for (int j = 0; j < taps; j++) {
                    double d = (double) p / PHASES - (j - halfWidth + 1);
                    double x = d / halfWidth;
                    double window = Math.abs(x) >= 1 ? 0 : bessel0(BETA * Math.sqrt(1 - x * x)) * norm;
                    double arg = 2 * fc * d;
                    row[j] = 2 * fc * (arg == 0 ? 1 : Math.sin(Math.PI * arg) / (Math.PI * arg)) * window;
                    sum += row[j];
                }
                for (int j = 0; j < taps; j++) table[p * taps + j] = (float) (row[j] / sum); // unity DC
            }
        }

        private static double bessel0(double x) {
            double sum = 1, term = 1, q = x * x / 4;
            for (int k = 1; k < 60 && term > 1e-17 * sum; k++) {
                term *= q / ((double) k * k);
                sum += term;
            }
            return sum;
        }
    }

    private volatile double pendingRatio = 1;
    private boolean drained;
    // Applied at the last flush; playback thread only.
    private double ratio = 1;
    private Kernel kernel;
    // Built in onFlush only; playback thread only.
    private final Map<Double, Kernel> kernels = new LinkedHashMap<Double, Kernel>(8, 0.75f, true) {
        @Override protected boolean removeEldestEntry(Map.Entry<Double, Kernel> eldest) {
            return size() > CACHED_KERNELS;
        }
    };
    private boolean prime; // fill the history with the first input frame at the next queueInput
    private int sampleRate, channels;
    private boolean isFloat; // set in onFlush, like the sample rate: onConfigure may run before the old stream drains
    private float[] history = new float[0]; // interleaved s16 values of input frames [base, base + count)
    private float[] coefficients = new float[0], sums = new float[0];
    private long base, outIndex, outOrigin;
    private int count;
    private double origin; // input position of output frame outOrigin; t(n) = origin + (n - outOrigin) * ratio

    /** Takes effect at the next flush (drain, setRatio, flush: Media3's parameter change). */
    void setRatio(float pitch) {
        pendingRatio = Math.max(MIN_RATIO, Math.min(MAX_RATIO, pitch));
    }

    @Override
    public boolean isActive() {
        return super.isActive() && Math.abs(pendingRatio - 1) >= 1e-4;
    }

    /** Playback thread: a seek or disable is coming, so the next flush must not carry the old tail. */
    void dropCarry() {
        drained = false;
    }

    /** Taps of the active kernel (0 when the stage is out of the pipeline). */
    int tapCount() {
        return kernel == null ? 0 : 2 * kernel.halfWidth;
    }

    /** Media duration of [playoutDuration] of this stage's output: exact, the ratio is fixed. */
    long getMediaDuration(long playoutDuration) {
        return (long) (playoutDuration * pendingRatio);
    }

    @Override
    protected AudioFormat onConfigure(AudioFormat input) throws UnhandledAudioFormatException {
        if (input.encoding != C.ENCODING_PCM_16BIT && input.encoding != C.ENCODING_PCM_FLOAT) {
            throw new UnhandledAudioFormatException(input);
        }
        return input;
    }

    @Override
    protected void onQueueEndOfStream() {
        drained = true;
    }

    @Override
    protected void onFlush() {
        boolean carry = drained;
        drained = false;
        double next = pendingRatio;
        if (!isActive()) { // the pipeline drops the stage: nothing to keep
            carry = false;
            kernel = null;
        } else if (kernel == null || kernel.scale != Math.max(1, next)) {
            Double scale = Math.max(1, next);
            kernel = kernels.get(scale);
            if (kernel == null) kernels.put(scale, kernel = new Kernel(scale));
        }
        boolean nowFloat = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT;
        if (inputAudioFormat.sampleRate != sampleRate || inputAudioFormat.channelCount != channels
                || nowFloat != isFloat || history.length == 0) {
            isFloat = nowFloat;
            sampleRate = inputAudioFormat.sampleRate;
            channels = Math.max(1, inputAudioFormat.channelCount);
            history = new float[(2 * MAX_HALF_WIDTH + BLOCK + 2) * channels];
            coefficients = new float[2 * MAX_HALF_WIDTH];
            sums = new float[channels];
            carry = false;
        }
        if (carry) {
            if (next != ratio) { // keep the position continuous across a ratio change
                origin += (outIndex - outOrigin) * ratio;
                outOrigin = outIndex;
            }
        } else {
            Arrays.fill(history, 0, MAX_HALF_WIDTH * channels, 0f);
            base = -MAX_HALF_WIDTH;
            count = MAX_HALF_WIDTH;
            outIndex = outOrigin = 0;
            origin = 0;
            prime = true;
        }
        ratio = next;
    }

    @Override
    protected void onReset() {
        pendingRatio = 1;
        drained = false;
        kernel = null;
        kernels.clear();
        sampleRate = channels = count = 0;
        history = new float[0];
    }

    @Override
    public void queueInput(ByteBuffer input) {
        final int sampleBytes = isFloat ? 4 : 2;
        int frames = input.remaining() / (sampleBytes * channels);
        if (frames == 0 || kernel == null) return;
        if (prime) { // a start from silence would dip for hw frames: start from the first frame instead
            prime = false;
            int first = input.position();
            for (int c = 0; c < channels; c++) {
                float v = isFloat ? input.getFloat(first + 4 * c) * 32768f : input.getShort(first + 2 * c);
                for (int i = 0; i < MAX_HALF_WIDTH; i++) history[i * channels + c] = v;
            }
        }
        long bound = (long) Math.ceil((frames + count) / ratio) + 2;
        ByteBuffer output = replaceOutputBuffer((int) Math.min(Integer.MAX_VALUE / 8, bound) * sampleBytes * channels);
        while (frames > 0) {
            int block = Math.min(frames, BLOCK);
            int at = count * channels;
            for (int i = 0; i < block * channels; i++) {
                history[at + i] = isFloat ? input.getFloat() * 32768f : input.getShort();
            }
            count += block;
            frames -= block;
            produce(output);
        }
        output.flip();
    }

    /** Writes every output frame whose kernel lies inside the received input, then drops spent history. */
    private void produce(ByteBuffer output) {
        final Kernel k = kernel;
        final int hw = k.halfWidth, taps = 2 * hw, ch = channels;
        final float[] table = k.table, coef = coefficients, hist = history, acc = sums;
        while (true) {
            double t = origin + (outIndex - outOrigin) * ratio;
            long i0 = (long) Math.floor(t);
            if (i0 + hw > base + count - 1) break;
            double position = (t - i0) * PHASES;
            int phase = (int) position, a = phase * taps, b = a + taps;
            float weight = (float) (position - phase);
            for (int j = 0; j < taps; j++) coef[j] = table[a + j] + weight * (table[b + j] - table[a + j]);
            int start = (int) (i0 - hw + 1 - base) * ch;
            Arrays.fill(acc, 0f);
            for (int j = 0, s = start; j < taps; j++, s += ch) {
                float c = coef[j];
                for (int channel = 0; channel < ch; channel++) acc[channel] += c * hist[s + channel];
            }
            for (int channel = 0; channel < ch; channel++) {
                if (isFloat) output.putFloat(acc[channel] / 32768f);
                else output.putShort((short) Math.max(-32768, Math.min(32767, Math.round(acc[channel]))));
            }
            outIndex++;
        }
        long next = (long) Math.floor(origin + (outIndex - outOrigin) * ratio);
        int drop = (int) (next - MAX_HALF_WIDTH - base);
        if (drop > 0) {
            System.arraycopy(hist, drop * ch, hist, 0, (count - drop) * ch);
            base += drop;
            count -= drop;
        }
    }
}
