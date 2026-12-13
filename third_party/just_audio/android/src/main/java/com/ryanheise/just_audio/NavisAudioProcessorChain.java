package com.ryanheise.just_audio;

import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.AudioProcessorChain;
import androidx.media3.exoplayer.audio.DefaultAudioSink;
import java.util.Arrays;

/**
 * Retains Media3 timing/silence semantics and applies EQ last. Sonic only time-stretches, at
 * (speed / pitch, 1); the pitch ratio is applied by {@link NavisPitchResampler} after it (BE-33), because
 * Sonic's own rate step is an unfiltered linear interpolator. Speed-only and null playback leave the
 * resampler out of the pipeline, so they are byte-identical to stock Media3.
 */
final class NavisAudioProcessorChain implements AudioProcessorChain {
    private final DefaultAudioSink.DefaultAudioProcessorChain timing =
            new DefaultAudioSink.DefaultAudioProcessorChain();
    private final NavisPitchResampler resampler = new NavisPitchResampler();
    private final AudioProcessor[] processors;

    NavisAudioProcessorChain(NavisEqualizerProcessor equalizer) {
        AudioProcessor[] original = timing.getAudioProcessors();
        processors = Arrays.copyOf(original, original.length + 2);
        processors[original.length] = resampler;
        processors[original.length + 1] = equalizer;
        equalizer.setPositionResetListener(resampler::dropCarry);
    }

    @Override public AudioProcessor[] getAudioProcessors() { return processors; }
    @Override public PlaybackParameters applyPlaybackParameters(PlaybackParameters parameters) {
        resampler.setRatio(parameters.pitch);
        timing.applyPlaybackParameters(new PlaybackParameters(parameters.speed / parameters.pitch, 1f));
        return parameters; // the sink's speed bookkeeping keeps the requested speed and pitch
    }
    @Override public boolean applySkipSilenceEnabled(boolean enabled) {
        return timing.applySkipSilenceEnabled(enabled);
    }
    @Override public long getMediaDuration(long duration) {
        return timing.getMediaDuration(resampler.isActive() ? resampler.getMediaDuration(duration) : duration);
    }
    @Override public long getSkippedOutputFrameCount() { return timing.getSkippedOutputFrameCount(); }
}
