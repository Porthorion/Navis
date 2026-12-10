package com.navis.app.navis

import android.content.Context
import android.media.MediaRouter2
import android.media.RouteDiscoveryPreference
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Publishes the active cast as a system media route (Android 11+), so SystemUI's output chip
 * reads the renderer's name. Dart drives [update]; the route service in
 * [NavisCastRouteProviderService] publishes it, and the system slider and "This phone" come back
 * to Dart as `setVolume` and `released`.
 */
object NavisCastRoute {
    /** Also the media session's volume control id (`NavisAudioService.remoteVolumeControlId`). */
    const val SESSION_ID = "navis-cast"
    const val ROUTE_ID = "navis-cast-route"

    /** Private to Navis: other apps never list this route. */
    const val FEATURE = "com.navis.app.feature.CAST_RENDERER"
    const val CHANNEL = "com.navis.app/cast_route"
    private const val TAG = "NavisCastRoute"

    data class State(val name: String, val volume: Int)

    enum class Op { Create, Update, Release, None }

    fun reduce(prev: State?, next: State?): Op = when {
        prev == next -> Op.None
        next == null -> Op.Release
        prev == null -> Op.Create
        else -> Op.Update
    }

    /** Implemented by the route service, which keeps this object free of API 30 classes. */
    internal interface Sink {
        fun publish(state: State)
        fun clear()
    }

    private var state: State? = null
    private var sink: Sink? = null
    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private var scan: AutoCloseable? = null

    @Synchronized
    fun attach(context: Context, messenger: BinaryMessenger) {
        appContext = context.applicationContext
        val ch = MethodChannel(messenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val name = call.argument<String>("name")
                    val volume = call.argument<Int>("volume")
                    if (name == null || volume == null) result.error("INVALID_ARG", "name and volume are required", null)
                    else {
                        update(State(name, volume.coerceIn(0, 100)))
                        result.success(null)
                    }
                }
                "clear" -> {
                    update(null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    @Synchronized
    fun update(next: State?) {
        val op = reduce(state, next)
        state = next
        runCatching {
            when (op) {
                Op.Create -> {
                    startScan()
                    sink?.publish(next!!)
                }
                Op.Update -> sink?.publish(next!!)
                Op.Release -> {
                    sink?.clear()
                    stopScan()
                }
                Op.None -> Unit
            }
        }.onFailure { Log.w(TAG, "Route $op failed", it) }
    }

    @Synchronized
    internal fun serviceCreated(service: Sink) {
        sink = service
        state?.let { runCatching { service.publish(it) }.onFailure { e -> Log.w(TAG, "Route publish failed", e) } }
    }

    @Synchronized
    internal fun serviceDestroyed(service: Sink) {
        if (sink === service) sink = null
    }

    /** The system slider moved. */
    @Synchronized
    internal fun volumeRequested(volume: Int) {
        channel?.invokeMethod("setVolume", volume.coerceIn(0, 100))
    }

    /** The user picked another output in the system switcher: hand the cast back, paused. */
    @Synchronized
    internal fun releasedBySystem() {
        update(null)
        channel?.invokeMethod("released", null)
    }

    /**
     * The system binds the route service only while someone scans for it, or while it holds a
     * session. Our own route callback is that scan, so the service is bound before the session
     * exists and the session then keeps it bound.
     */
    private fun startScan() {
        val app = appContext ?: return
        if (scan != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        scan = registerScan(app)
    }

    private fun stopScan() {
        runCatching { scan?.close() }
        scan = null
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun registerScan(app: Context): AutoCloseable {
        val router = MediaRouter2.getInstance(app)
        val callback = object : MediaRouter2.RouteCallback() {}
        router.registerRouteCallback(
            app.mainExecutor,
            callback,
            RouteDiscoveryPreference.Builder(listOf(FEATURE), false).build(),
        )
        return AutoCloseable { router.unregisterRouteCallback(callback) }
    }
}
