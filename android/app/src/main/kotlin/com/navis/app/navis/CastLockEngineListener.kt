package com.navis.app.navis

import io.flutter.embedding.engine.FlutterEngine
import java.lang.ref.WeakReference

/** Dart is gone when the engine is destroyed or restarted, so nothing else can release the cast locks. */
internal class CastLockEngineListener(private val release: () -> Unit) : FlutterEngine.EngineLifecycleListener {
    override fun onPreEngineRestart() = release()
    override fun onEngineWillDestroy() = release()
}

/** The cached engine is re-attached on every activity start: add the listener once per engine. */
internal class CastLockEngineGuard {
    private var attached = WeakReference<Any>(null)

    @Synchronized
    fun attachOnce(engine: Any, add: () -> Unit) {
        if (attached.get() === engine) return
        attached = WeakReference(engine)
        add()
    }
}
