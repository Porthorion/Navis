# Casting platform notes

Casting is behind `NAVIS_CASTING`; see [../features/casting.md](../features/casting.md).

## Android

- The cast Wi-Fi lock needs `ACCESS_WIFI_STATE` and `WAKE_LOCK` only; the
  foreground service type stays `mediaPlayback`. No multicast lock, no
  `NEARBY_WIFI_DEVICES` (both belong to discovery in phase 3). A manifest test
  pins this.
- Raising `targetSdk` to 37 must ship the `ACCESS_LOCAL_NETWORK` runtime
  permission together with it: the LAN media server and renderer traffic are
  blocked without it.
- Screen-off survival of a cast session is verified on a real phone before a
  release, not on the emulator.

## iOS and macOS

- iOS: `NSLocalNetworkUsageDescription` names music servers, TVs and speakers,
  and `NSAppTransportSecurity` sets `NSAllowsLocalNetworking = YES` with
  `NSAllowsArbitraryLoads = NO`. No `NSBonjourServices` and no multicast
  entitlement until discovery (phase 3).
- macOS: `Release.entitlements` carries `com.apple.security.network.server`
  next to `network.client`. It has no effect until the app is sandboxed.

## Windows

The installer adds no firewall rule. If the user dismisses or denies the
Defender prompt for the listener, the renderer cannot connect and the failure is
silent until phase 3 surfaces it in the UI.
