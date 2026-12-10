package com.navis.app.navis

import android.media.MediaRoute2Info
import android.media.MediaRoute2ProviderService
import android.media.RoutingSessionInfo
import android.os.Build
import android.os.Bundle
import androidx.annotation.RequiresApi

/**
 * One route and one session ([NavisCastRoute.SESSION_ID]) named after the cast renderer. SystemUI
 * matches the media session to it and shows its name on the output chip. The session is owned by
 * this app (client package = ours), which is how SettingsLib picks it as the current device.
 */
@RequiresApi(Build.VERSION_CODES.R)
class NavisCastRouteProviderService : MediaRoute2ProviderService(), NavisCastRoute.Sink {
    private var published = false

    override fun onCreate() {
        super.onCreate()
        NavisCastRoute.serviceCreated(this)
    }

    override fun onDestroy() {
        NavisCastRoute.serviceDestroyed(this)
        super.onDestroy()
    }

    override fun publish(state: NavisCastRoute.State) {
        val route = MediaRoute2Info.Builder(NavisCastRoute.ROUTE_ID, state.name)
            .addFeature(NavisCastRoute.FEATURE)
            .setConnectionState(MediaRoute2Info.CONNECTION_STATE_CONNECTED)
            .setVolumeHandling(MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE)
            .setVolumeMax(100)
            .setVolume(state.volume)
            .apply { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) setType(MediaRoute2Info.TYPE_REMOTE_SPEAKER) }
            .build()
        notifyRoutes(listOf(route))
        val session = RoutingSessionInfo.Builder(NavisCastRoute.SESSION_ID, packageName)
            .setName(state.name)
            .addSelectedRoute(NavisCastRoute.ROUTE_ID)
            .setVolumeHandling(MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE)
            .setVolumeMax(100)
            .setVolume(state.volume)
            .build()
        if (published) {
            notifySessionUpdated(session)
        } else {
            notifySessionCreated(REQUEST_ID_NONE, session)
            published = true
        }
    }

    override fun clear() {
        val wasPublished = published
        published = false
        if (wasPublished) notifySessionReleased(NavisCastRoute.SESSION_ID)
        notifyRoutes(emptyList())
    }

    override fun onSetRouteVolume(requestId: Long, routeId: String, volume: Int) = NavisCastRoute.volumeRequested(volume)

    override fun onSetSessionVolume(requestId: Long, sessionId: String, volume: Int) = NavisCastRoute.volumeRequested(volume)

    override fun onReleaseSession(requestId: Long, sessionId: String) = NavisCastRoute.releasedBySystem()

    // A cast starts only from inside the app, never from the system switcher.
    override fun onCreateSession(requestId: Long, packageName: String, routeId: String, sessionHints: Bundle?) = refuse(requestId)

    override fun onSelectRoute(requestId: Long, sessionId: String, routeId: String) = refuse(requestId)

    override fun onDeselectRoute(requestId: Long, sessionId: String, routeId: String) = refuse(requestId)

    override fun onTransferToRoute(requestId: Long, sessionId: String, routeId: String) = refuse(requestId)

    private fun refuse(requestId: Long) = notifyRequestFailed(requestId, REASON_ROUTE_NOT_AVAILABLE)
}
