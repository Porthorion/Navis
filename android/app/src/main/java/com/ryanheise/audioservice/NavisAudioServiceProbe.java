package com.ryanheise.audioservice;

/** Reads the shared audio session without bootstrapping a Flutter engine. */
public final class NavisAudioServiceProbe {
    private NavisAudioServiceProbe() {}

    public static boolean sessionActive() {
        AudioService service = AudioService.instance;
        return service != null && defersSync(service.isPlaying(), service.getProcessingState());
    }
    /** True while the app's own engine is cached by audio_service. */
    public static boolean appEngineAlive() {
        return io.flutter.embedding.engine.FlutterEngineCache.getInstance()
            .contains(AudioServicePlugin.getFlutterEngineId());
    }
    public static boolean defersSync(boolean playing, AudioProcessingState state) {
        return playing || state == AudioProcessingState.loading || state == AudioProcessingState.buffering;
    }
}
