# Casting platform notes

Casting is behind `NAVIS_CASTING`; see [../features/casting.md](../features/casting.md).

## Android

- The cast Wi-Fi lock needs `ACCESS_WIFI_STATE` and `WAKE_LOCK` only; the
  foreground service type stays `mediaPlayback`. The discovery multicast lock
  (`navis:ssdp`) is separate from the cast lock (`navis:cast`); no
  `NEARBY_WIFI_DEVICES`. A manifest test pins the permissions.
- Raising `targetSdk` to 37 must ship the `ACCESS_LOCAL_NETWORK` runtime
  permission together with it: the LAN media server and renderer traffic are
  blocked without it.
- Screen-off survival of a cast session is verified on a real phone before a
  release, not on the emulator.

## iOS and macOS

- iOS: `NSLocalNetworkUsageDescription` names music servers, TVs and speakers,
  and `NSAppTransportSecurity` sets `NSAllowsLocalNetworking = YES` with
  `NSAllowsArbitraryLoads = NO`. No `NSBonjourServices` and no multicast
  entitlement are declared; whether iOS discovery works without one is a
  real-device check (manual add is the plan B).
- macOS: `Release.entitlements` carries `com.apple.security.network.server`
  next to `network.client`. It has no effect until the app is sandboxed.

## Windows

The installer adds no firewall rule. If the user dismisses or denies the
Defender prompt for the listener, the renderer cannot connect and the failure is
silent: the stall watchdog recovers twice, then hands playback back with the
usual notice.
