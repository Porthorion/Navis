# Casting (1.6, in progress)

Casting is behind the compile-time flag `NAVIS_CASTING`
(`--dart-define=NAVIS_CASTING=true`, `AppConstants.castingEnabled`). It
defaults to off: `castingEnabledProvider` is false and all cast UI is hidden.
Issue #2 holds the design.

## Contract

UI talks only to the providers in `lib/src/features/casting/casting_providers.dart`:
`castingEnabledProvider`, `castControllerProvider`, `castSessionProvider`,
`castDiscoveryProvider`, `castNoticesProvider`, `castDeviceSettingsStoreProvider`
and `castApiKeyControllerProvider`. The types live in `domain/cast_models.dart`
and the interfaces in `domain/cast_controller.dart`. Until the real UPnP/Cast
implementations land, the cast controller and the settings store default to the
in-memory `FakeCastController` (`data/fake_cast_controller.dart`), which tests
script directly; a real implementation overrides `castControllerProvider` and
`castDeviceSettingsStoreProvider` together. `castApiKeyControllerProvider` is
not part of that pair: its default is the standalone `NavisCastApiKeyController`
(keys follow the signed-in account and work in settings with no cast session).
The only user-visible events are the `CastNotice` types (`HandedBackAfterFailure`,
`ApiKeyNeeded`, `FirstDirectTokenCast`, plus the Sonos pair `SonosUpnpDisabled` and
`SonosDirectTokenRefused`).

Sonos contract (shared, BE-owned): `CastDeviceKind.sonos`; `CastDevice.group`
(`CastGroupInfo`, a standalone room is a group of one) and `CastDevice.issue`
(`CastDeviceIssue.upnpDisabled`, also `ManualDeviceResult.upnpDisabled`);
`CastCapabilities.groups` / `memberVolume`; `CastSessionState.members`
(`CastGroupMember`; `volume` is the group volume when `groups`);
`CastController.joinGroup` / `leaveGroup` / `setMemberVolume` (no-ops on UPnP,
whose capabilities are false). On Sonos a join points the room at the group
(`x-rincon:`; a room that coordinates another group breaks it up), a member
leaves as its own group, and the coordinator leaves by delegating the group to
another verified room, which the session follows (the session device becomes
that room); rooms of the other Sonos generation and rooms Navis could not
verify are refused, and groups exist only on Sonos. Sonos offers only the `kSonosCompatibilityFlags`
toggles (`always_transcode_mp3`, `no_volume`); `poll_only` and
`plain_protocol_info` are forced. `FakeCastController.addSonosFixtures()` seeds a
two-room group, a lone room and a UPnP-disabled room.

## Device settings and known devices

With `NAVIS_CASTING` on, `castDeviceSettingsStoreProvider` is the
`DriftCastDeviceSettingsStore` over the `cast_devices` table (schema 123);
with it off the fake. One row per device id: the settings columns (`gapless`,
`enabled_flags`, `volume_step` clamped 1..25, `stream_mode`, `supports_set_next`
null until probed) and the identity columns (`kind`, `name`, `location`,
`manual`, `last_seen`). `write` upserts settings only; `remember` upserts
identity only. A row whose `name` is null holds settings alone and is not a
known device (`watchKnownDevices` lists named rows, newest `last_seen` first;
`forget` deletes the row with its settings). A never-seen id reads defaults
with the frozen UPnP flag ids (`kUpnpCompatibilityFlags`, `labelKey == id`:
`poll_only`, `stop_before_load`, `plain_protocol_info`, `always_transcode_mp3`,
`no_volume`). A flag id no longer in that list is ignored on read and kept on
write. Sign-out (both forms), the wipe and the library reset keep the table:
they describe the LAN, not the account. `app_settings.cast_direct_token_note_shown`
(default false) is the once-only direct-token note bit for the controller.

## Casting state on player surfaces

While the session is not idle (flag on), `presentation/cast_availability.dart`
is the single gate: `castActiveDeviceNameProvider`, `castActiveProvider` and
`castFeatureUnavailableProvider(CastFeature)`, which is true only when casting
and the receiver's `CastCapabilities` lacks the feature. Surfaces: the "Playing
on {device}" Now Playing line and queue subtitle (`CastTitleWithStatus`), the
phone mini-bar `CastButton(onlyWhileActive: true)`, the desktop mini-window
"Cast to Device" overflow entry, and the EQ/speed quick buttons (the desktop
bar keeps an empty slot for each so the transport stays centred), the EQ,
speed, crossfade and ReplayGain settings rows ("Not available while casting";
the ReplayGain coverage block is hidden), the Speed & Pitch and ReplayGain info
lines, mini-window Speed & Pitch (disabled, with the reason as its subtitle),
and seek bars and lyrics tap-to-seek. `CastButton` is disabled with "Radio
can't be cast yet" while a radio station plays and nothing is cast.

Volume goes through `CastVolumeBuilder` (`cast_aware_volume_slider.dart`):
`CastAwareVolumeSlider` (every desktop volume slider) and the Now Playing
settings-sheet slider both use it. While casting it shows the receiver volume
and drives `setVolume` on the receiver, never the local player. A value just
set holds until the receiver reports a new volume or 2 s pass, so the slider
does not snap back. While connecting it shows the local volume, disabled; with
no receiver volume control the slider and mute button are disabled with
"Volume is set on {device}". `castRestoreVolumeProvider` keeps the pre-mute
level for all of them and resets when casting ends or the device changes.

On the phone info chip, tapping cycles pages and holding "Playing on {device}"
opens the picker; when casting starts the chip jumps to that page. In the wide
grid a click or hold on the cell opens the picker.

## API keys

Direct-mode URLs and the proxy's upstream fetches prefer an OpenSubsonic API
key over the account password (`buildSubsonicApiKeyQuery` emits only `apiKey`,
`v`, `c`, `f`; `SubsonicAuthType` and `connectionIdentity` are unchanged).
`CastApiKeyState` per server account:

- `unsupported`: the stored capabilities lack `apiKeyAuthentication` (Navidrome
  0.65+ has it).
- `pasteRequired`: supported, no key stored for this server URL and account.
  `canCreateNavisKey(serverId)` (sync, from the loaded capabilities) is true
  only for Navidrome with the extension; other key servers take a paste only.
- `navisManaged`: a key is stored and verified (created by Navis, or pasted).
- `rejected`: the server answered error 44 (`markRejected`); the entry stays so
  a revoke can still delete its player.

The controller does nothing until a state is read (no startup I/O); the first
`stateFor`/`changesFor` loads the state and emits it.

**Create (Navidrome).** `createNavisCastKey` keeps a stored key that still
verifies (no login). Otherwise it logs in with the account password
(`POST /auth/login`, JWT in memory for that one call), deletes only the stored
player id, creates the player `Navis cast <installId>` (`POST /api/player`, a
`Random.secure` `nds_` + 22 base62 key, auth header `X-ND-Authorization`),
verifies with a bare `ping.view?apiKey=` and stores
`{key, playerId, installId}` in secure storage under
`navis.cast.api_key.<serverId>`, where `serverId` is `integrationAccountScopeFor(url, username)` (the
value of `integrationAccountScopeProvider`), so another URL or account never
finds the key. The install id is random per entry, so devices
on one account never replace each other's players. Login 401/403/404, a
redirect or a plain-http host that is not private fall back to `pasteRequired`.

**Paste.** The key is verified first: ok is stored with no player id, 44 gives
`rejected`, unreachable throws (so does a plain-http host that is not private:
the key is never sent there). Pasting over a Navis-created entry first deletes
that entry's player (its id stays if that fails, so a later revoke retries);
pasting the stored key again changes nothing. A pasted key reports `navisManaged`.

**Revoke.** `DELETE /api/player/{id}` (best effort, so an offline revoke still
works), then the local key is deleted, even when the stored entry cannot be
read. A pasted key is only forgotten locally. Sign-out revokes before the
password is cleared (`revoke cast API key`, 10 s) and, inside the `finally`
beside "clear authentication", disposes the controller and deletes every stored
cast key (the active account's by name first, so an unreadable key listing
cannot leave it behind). A create still running then finds the controller
disposed or the account gone, deletes the player it made and stores nothing.
`hydrate` runs on the same per-account queue as create, paste and revoke, and
the automatic load happens once per account.

**Security.** The password and JWT exist only inside one call and are never
logged or stored; exceptions carry a reason and status, never a URI. Plain-http
logins check the connected socket's remote address (loopback, RFC 1918,
link-local, IPv6 ULA, 100.64/10) before any byte is written, ignore proxies and
never follow redirects. All native-client requests use `createNavisHttpClient`
(app User-Agent). A secure-storage read failure throws `CredentialReadException`
and never reads as "no key"; clone runs keep keys in memory only.

## UPnP control

`UpnpCastController` (`data/upnp_cast_controller.dart`) is the real
`CastController` when `NAVIS_CASTING` is on (`castControllerProvider`); with the
flag off the fake is used and nothing opens a socket. Building it does no I/O.

- **Discovery** (`data/upnp/upnp_discovery.dart`): periodic multicast SSDP
  M-SEARCH plus alive/byebye, a manual add by IP, `host[:port]` (the SSDP port,
  default 1900) or description URL (`addManualDevice`; local addresses only, the
  vetted IP is pinned and stored). Multicast failures surface as
  `CastDiscoveryBlock` values; Android takes a multicast lock while scanning.
  Sonos (`kind: sonos`): a `ZonePlayer` root is kept with its embedded renderer
  (`ssdp_io.dart`, `FoundRenderer.sonos`); the speaker's `GetZoneGroupState`
  (`data/sonos/zone_group_state.dart`) lists every visible room once per scan
  (invisible subs, bonded channels and bridges never), so adding one speaker by
  hand lists the household. A room is listed only after its own description at
  the topology's private-IPv4 Location answers the same UDN; a failed topology
  (501 on large households) leaves a single room. A 403 description (UPnP off
  in the Sonos app) is `CastDeviceIssue.upnpDisabled` / `ManualDeviceResult.upnpDisabled`.
- **Transport** (`data/upnp/upnp_transport.dart`): AVTransport over one serial
  SOAP lane. The `AdvanceReducer` (`data/upnp/advance_reducer.dart`) is the
  single place that decides "the renderer moved on", fed by GENA events and
  polls alike, so an advance is never counted twice. Gapless uses
  `SetNextAVTransportURI` once the renderer plays the current track; a refusal
  (401/602, an empty readback, or an end-ignore after a readback confirmed the
  next 10 s or more before the end) stores `supports_set_next = false`, and the
  track after is then loaded by hand. A stall watchdog (10 s, 15 s after a load
  or advance; two recoveries, forgiven after 30 s of progress) re-sets the URI
  and seeks back; the third stall is `RemoteFailed` and hands playback back.
- **GENA** (`data/upnp/gena_subscriber.dart`): SUBSCRIBE with the media
  server's callback URL, renewal at half the granted timeout, resync on a moved
  SID, stale and duplicate SEQs ignored, a NOTIFY that beats the SUBSCRIBE
  answer is held for 2 s. When GENA gives up, or the `poll_only` flag is set,
  polling alone drives the session (1 s while live, 5 s idle).
- **Hand-back**: a failure, a lost media-server session or a takeover by
  another controller returns playback to the local deck at the last known
  position, paused, with one `HandedBackAfterFailure` notice. Sign-out stops the
  renderer and closes the server first. The app returning to the foreground
  calls `RemoteTransport.resume` (poll now, renew GENA, never a blind advance).
- **Tunables** (decision 10; measured against gmrender-resurrect, re-tuned on
  real hardware before the flag goes on): `_livePoll` 1 s, `_idlePoll` 5 s,
  `_stall` 10 s, `_stallAfterLoad` 15 s, `_maxRecoveries` 2,
  `_recoveryForgiven` 30 s (`upnp_transport.dart`); the controller's stop cap
  (1 s) and Wi-Fi lock refresh (5 min).
- **Device settings** (Playback settings > Cast Devices): gapless, volume step,
  stream mode and the compatibility flags `poll_only`, `stop_before_load`,
  `plain_protocol_info`, `always_transcode_mp3`, `no_volume`.

## LAN media server (proxy mode)

`CastMediaServer.openSession` (`data/cast_media_server.dart`) binds the private
address the OS routes to the renderer, never a wildcard, and serves only that
renderer (peer-IP check; every denial is the same empty 404).
`castRoutedAddress` picks the bind address: Dart cannot read a client socket's
local address, so it lists the private IPv4 interface addresses (no CGNAT;
loopback only for a loopback renderer, link-local only for a link-local one),
ranks those whose subnet contains the renderer first, then physical
interfaces before virtual ones (docker, virbr, VPN tunnels), then by shared
leading bits with the renderer, and probes the first three with
a connect from that source address. A source that cannot route tries the next;
a timeout or refusal stops the search and is rethrown. None private is
`publicBindAddress`. The probe proves only that the renderer answers us: a host
firewall (Windows public profile, macOS app firewall) or NAT in front of us can
still block the renderer's inbound fetch. The path token
`/c/<token>/` is redacted to `/c/REDACTED/` in logs and traces
(`redactCredentialQueryParameters`).

`registerQueueSource(IndexedAudioSource, {tag})` maps what the resolver produced
to an adapter and never throws for an unservable kind
(`CastSourceRegistered(url)` or `CastSourceUnsupported(reason)`): a `file:`
`UriAudioSource` (a permanent download or a completed rolling-cache file) is
served from disk with no network; an http(s) `UriAudioSource` is relayed
upstream (credentials stay on the device, app User-Agent; every cold request is
a new upstream fetch); `LockCachingAudioSource` and `LockCacheFollowerSource` go
through their writer, so only on those (mobile, where the resolver builds a
lock-cached stream) an uncached song is fetched once and fills the rolling
cache. On desktop the resolver returns `directStream` with a sidecar download:
the queue holds a plain http `UriAudioSource`, which the proxy relays upstream.
While a remote deck is active the sidecar chain is not started
(`_syncSidecarChain`), so a cold desktop song is fetched once. A source with a non-zero `positionOffset` (an offset transcode),
HLS/DASH, radio and any other kind are `Unsupported`. The source order
(permanent download, rolling cache, stream) is the resolver's, untouched. The
format comes from the file, cache path or `resolvedFormat` extra.

`castMediaServerProvider` (`casting_providers.dart`, `CastMediaServerHost`) owns
at most one open session: opening a new one closes the old. It is closed when
the provider is disposed, when `integrationAccountScopeProvider` moves to a
different non-null account (server switch; a transient null while the server
config reloads is ignored) and by sign-out (`close cast session`, 5 s, the first
teardown step, for `clear()` and `signOutKeepData()`); a `close` that
overtakes an open still binding discards the new session. A connectivity change
re-resolves the route to the renderer: the same local address keeps the session,
anything else (or an unreachable renderer) ends it with
`CastMediaSessionEnd.sessionLost`, without rebinding.

**Lifecycle hardening.** `open` throws `CastSignedOut` when
`integrationAccountScopeProvider` is null at that moment (the diagnostics route
answers 409 `{error: 'signed out'}`), so a session can never start after
sign-out. `_closeCurrent` waits at most 5 s for the old session's `close`; past
that it drops the reference and releases the keep-alive, so the next `open`
binds anyway. The release is guarded per session, so it fires exactly once even
when the hung close finishes later.

**Keep-alive and the Android Wi-Fi lock.** `castSessionKeepAliveProvider` is
`CastWifiLockKeepAlive` (`data/cast_wifi_lock_keep_alive.dart`):
`onSessionOpened` calls `acquireCastWifiLock` and `onSessionClosed` calls
`releaseCastWifiLock` on the existing `com.navis.app/power` channel
(`powerChannel`, shared with the battery-optimisation tip), serially, only on
Android. A `PlatformException` or `MissingPluginException` is logged at debug
and swallowed, never thrown into the host. `MainActivity.kt` holds one process
wide `WifiManager.WifiLock` (`WIFI_MODE_FULL_HIGH_PERF`, which Android 14+ maps
to low-latency; tag `navis:cast`, not reference counted, as media3's
`WifiLockManager` does), so acquire and release are idempotent. Only the session
close releases it: the audio_service engine is cached, so a cast outlives the
activity and `cleanUpFlutterEngine` drops only the discovery multicast lock. The CPU wake lock times out after 10
minutes and every `acquireCastWifiLock` call re-arms it, so the controller must
re-acquire periodically while casting (B7a). Process death frees all of them. The manifest adds only `ACCESS_WIFI_STATE`
(`WAKE_LOCK` was already declared) and the foreground service type stays
`mediaPlayback`. Whether a session survives screen-off on a real phone is a
pre-production check on hardware, not something the emulator proves (it only
shows the lock is taken and dropped: `adb shell dumpsys wifi | grep -i navis`).

**Security model on the LAN.** The `/c/<token>/` path token is not a secret:
anyone on the LAN who can ask the renderer for its URL learns it. The barrier
is the peer-IP check (only the renderer's address is served; everything else
gets the same empty 404). Upstream credentials never leave the device.

**Key flow.** The proxy's upstream fetches use the stored OpenSubsonic API key
when one exists (see "API keys"); the key is attached by the device, never put
in a URL handed to the renderer.

Playback keeps the current, next and previous songs out of rolling-cache
eviction (`_rollingCacheKeepSongIds`, `rollingCacheProtectedSongIds`). A test
checks that this set contains the songs behind `castQueueSources()` (current and
next), and another that a song named in `keepSongIds` survives `enforceBudget`
while a session serves it.

### Diagnostics (clone mode only, refused with 403 otherwise)

- `POST /v1/cast/proxy/session {renderer, port, advertiseHost?}`: opens a
  session (closing any other), registers the handler's current and next queue
  sources (`NavisAudioHandler.castQueueSources`, shuffle and loop-all aware) and
  the cached cover (`MediaItem.extras['artCacheFile']`), and returns
  `{address, port, current, next, artUrl}` where `current`/`next` are
  `{url}` or `{unsupported: reason}`. A `CastServerException` answers 409
  `{error: <CastServerFailure name>}`; 503 `native handler unavailable`, 409
  `nothing playing`, 400 on a bad body.
- `GET /v1/cast/proxy`: `{open: false}` or `{open, address, port, kindCounts,
  requests, ranged, head, notFound, bytes, upstreamRequests, wrongPeerDrops,
  revocations, keepAlive, wifiLock}` (`wifiLock` is whether the keep-alive
  reports its Wi-Fi lock held); no URLs or tokens.
- `POST /v1/cast/proxy/close`.

Cast control routes (also clone-only; they drive `castControllerProvider`, so
with `NAVIS_CASTING` off they act on the fake). Responses never contain API
keys, passwords or full stream URLs.

| Route | Body | Answer |
|---|---|---|
| `GET /v1/cast/state` | none | `{session: {status, deviceId, streamMode, volume}, scanning, block, devices: [{id, name, kind, manual}], transport}`; `transport` is null when idle or with the fake, else `{advances, watchdogRecoveries, polls, notifies, wrongPeerDrops, setNextSupported}` |
| `POST /v1/cast/discover` | none | starts discovery, same body as state |
| `POST /v1/cast/connect` | `{deviceId}` or `{address}`, optional `advertiseHost` | `address` is a manual add first (`deviceId` wins when both are given); `advertiseHost` applies to this connect only; 400 bad body, 404 unknown device, 409 `{error: <ManualDeviceResult name>}` when the add fails; else state after the connect |
| `POST /v1/cast/disconnect` | none | hand-back, same body as state |
| `POST /v1/cast/debug` | `{action: dropNotify, enabled?}` or `{action: revokeCurrent}` | `dropNotify` makes GENA ignore NOTIFYs until `enabled: false`; `revokeCurrent` unregisters the current and queued next entries so the renderer's next GET fails (watchdog recovery, then hand-back). 400 bad action, 409 `not casting`, or `not supported by this session` (`dropNotify` on a poll-only session) |

`advertiseHost` (an IP literal) only sets the address the media server
advertises to the renderer for this clone session, like `advertiseHost` on
`/v1/cast/proxy/session`. Counters: `advances` counts every `RemoteAdvanced`
(GENA, poll or manual), `watchdogRecoveries` every recovery attempt,
`polls` every renderer poll, `notifies` every received NOTIFY (dropped ones
included), `wrongPeerDrops` the media server's peer-check drops.
`POST /v1/playback/recovery-fixture` finds the handler behind the desktop
MPRIS/SMTC wrappers (`navisAudioHandlerOf`), so it no longer answers 503 there.
