package com.ryanheise.just_audio;

import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.AudioProcessorChain;
import androidx.media3.common.audio.SonicAudioProcessor;

/**
 * Sonic, the pitch stage, then the EQ. Sonic only time-stretches, at (speed / pitch, 1); the pitch ratio is
 * applied by {@link NavisPitchResampler} after it (BE-33), because Sonic's own rate step is an unfiltered
 * linear interpolator. Speed-only and null playback leave the resampler out of the pipeline, so they are
 * byte-identical to stock Media3.
 *
 * <p>This is not {@code DefaultAudioProcessorChain}: that one carries Media3's silence skipper, which is
 * 16-bit only and throws on a float format. Navis never applies skip-silence, so the chain reports it off
 * and no skipped frames (#1428). Every stage takes PCM_16BIT or PCM_FLOAT and outputs what it receives.
 */
final class NavisAudioProcessorChain implements AudioProcessorChain {
    private final SonicAudioProcessor sonic = new SonicAudioProcessor();
    private final NavisPitchResampler resampler = new NavisPitchResampler();
    private final AudioProcessor[] processors;

    NavisAudioProcessorChain(NavisEqualizerProcessor equalizer) {
        processors = new AudioProcessor[] {sonic, resampler, equalizer};
        equalizer.setPositionResetListener(resampler::dropCarry);
    }

    @Override public AudioProcessor[] getAudioProcessors() { return processors; }
    @Override public PlaybackParameters applyPlaybackParameters(PlaybackParameters parameters) {
        resampler.setRatio(parameters.pitch);
        sonic.setSpeed(parameters.speed / parameters.pitch);
        sonic.setPitch(1f);
        return parameters; // the sink's speed bookkeeping keeps the requested speed and pitch
    }
    @Override public boolean applySkipSilenceEnabled(boolean enabled) { return false; } // ponytail: Navis never skips silence
    @Override public long getMediaDuration(long duration) {
        long stretched = resampler.isActive() ? resampler.getMediaDuration(duration) : duration;
        return sonic.isActive() ? sonic.getMediaDuration(stretched) : stretched;
    }
    @Override public long getSkippedOutputFrameCount() { return 0; }
}
