# Casting (1.6, in progress)

Casting is behind the compile-time flag `NAVIS_CASTING`
(`--dart-define=NAVIS_CASTING=true`, `AppConstants.castingEnabled`). It
defaults to off: `castingEnabledProvider` is false and all cast UI is hidden.
Dev-channel builds from `tool/dev_app.sh` (`run`, `linux`, `apk`, `apk-debug`,
`auto`, `dhu`, so also `tool/dev_release.sh` APKs) turn it on; stable release
builds (`tool/release.sh`, `dev_app.sh linux-release`) and sync-scenario clones
leave it off.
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
`ApiKeyNeeded`, `FirstDirectTokenCast`, the Sonos pair `SonosUpnpDisabled` and
`SonosDirectTokenRefused`, and the Google Cast trio `DirectTokenRefused(deviceName, kind)`,
`CastKeepAppOpen` (iOS proxy session) and `FirstCastKeyDirect` (once per install)). UX copy for
the trio is pending. `CastApiKeyController.revokeCastKeys(serverId)` backs the settings "Revoke cast
keys now" action: it first hands a live Cast session back (the controller's `beforeRevokeAll`, wired
by the session phase; the session's STOP and its own key revoke start before the delete-all), then deletes every `navis-cast-` player of the account's own user, other devices' included (an admin's list
holds every user's players; rows are matched on `userName`, case-insensitively, and
another user's are never touched), and returns how many players it deleted. A failed delete keeps its name
recorded. It never touches the stored `Navis cast <installId>` key.

Rendered casting (BE-15 R1 Linux and Windows, BE-32 Android; macOS and iOS stay
passthrough): a proxy session with a host session, `audioProcessing == auto` and
a device without `no_rendered` builds one `RenderCache` per session (dir
`<app cache>/render`, swept at open, cancelled, awaited and emptied by the
hand-back and sign-out before the media server session closes). The deck then
bakes ReplayGain, EQ and (UPnP only) speed into a WAV; `replayGain`, `eq`,
`rendered` and `applyNow` in the session capabilities follow the deck, per
track. A renderer that rejects the WAV is replayed as passthrough; three such
`refused` rejections, each confirmed by the renderer starting the retry, store
the reserved id `no_rendered` for that device (read-only
`CastDeviceSettings.noRendered`, kept by every write, cleared by writing
`audioProcessing: off`) and the deck stops rendering for the session. A
`neverStarted` stall or a lost link never counts.

Crossfade while casting (BE-31, rendering decks only: UPnP and Google Cast):
with crossfade on every cast track is rendered (even an identity spec), and
the deck serves N as a composite: N's WAV up to its last fade-out, then a
late-bound tail slot. The slot locks the first time a read of the current
token needs a tail byte, either the mixed tail (N faded out plus N+1's head
faded in, `crossfade_mix.dart`, resampled when the rates differ) or N's plain
tail; a locked slot always serves its locked bytes. The deck then queues T, N+1
trimmed by the fade (`RemoteMedia.headTrim`), as the next entry. The bridge
(`proxyPresenter`) registers a composite or slice with
`CastMediaSession.registerSlices` on **every** present, even for the same
token, so a re-presented current gets a fresh, unlocked slot; reads are paced
to the renderer's playhead plus a lead. The deck's `capabilities.crossfade`
(SetNext supported now, readback confirmed or known unusable, setting on) feeds
the session capability; the handler never starts its local two-deck fade on a
remote deck and pushes the setting with `NavisPlayer.setCrossfade`. A
hand-back takes the deck's `handBackPoint` (index and position as a pair).
Auto-off (UPnP, counted on baked boundaries only): 12 misses in a block of 20
(`CrossfadeAutoOff`) turns crossfade off for the session and stores the dated
id `no_crossfade:<epochDay>` (30 days); repeated paced stalls store
`xf_stall:<epochDay>` (14 days), a second trip inside it `no_crossfade`. Both
are read-only (`CastDeviceSettings.noCrossfade`/`crossfadeStall`), expire on
read, and `audioProcessing: off` clears them. An ignored SetNext on a baked
boundary never stores `supportsSetNext = false`.

Cast (Google Cast, same deck and bridge): the queue is the receiver's gapless
path, so `gaplessNow` is `CastTransport.queuesGapless` (false once a
QUEUE_LOAD, QUEUE_INSERT or QUEUE_REMOVE is refused: plain slots, capability
off) and the lock's readback gate is `nextConfirmed` (the queued next has an
itemId). The mixed lock inserts T and removes the old next (QUEUE_INSERT, then
QUEUE_REMOVE) within the same 0.8 x lock-timeout budget as UPnP; a slow or
failed insert gives a plain tail and the full next. Every queue item carries
`preloadTime` (the deck's crossfade lead, `defaultCrossfadeLead`, 10 s). The
receiver is not gapless between items, so a fade is followed by the receiver's
own inter-item gap (unmeasured on real hardware; expect 0.2 to 1 s), which can
sound worse than plain gapless without a fade. The transport measures it per
baked boundary from the statuses (wall time minus the media time they report)
and the controller judges it: a landing on T with a gap over 1.5 s, or a flip
to the replaced full next, is a miss; 12 misses in a block of 20 turn
crossfade off **for the session only**. Nothing is persisted on Cast (no dated
id, no `cast_devices` flag) until real Shield numbers exist; UPnP persistence
is unchanged. A landing whose gap never arrives (pause, seek or load in
between) stays uncounted, as does a refused slice (the existing passthrough
retry path).

Render contract (shared, BE-owned): `CastCapabilities.rendered` (the current track is
Navis-rendered, so EQ/speed/ReplayGain changes apply from the next track) and
`applyNow` ("Apply now" is offered; only while `rendered`, never on Cast), both
false by default; `CastController.applyProcessingNow()` (no-op unless `applyNow`,
failures silent); `CastAudioProcessing { auto, off }` and
`CastDeviceSettings.audioProcessing` (default `auto`; `off` = always
passthrough). `off` is stored without a schema change as the reserved id
`audio_processing_off` in `cast_devices.enabled_flags`; it never shows in
`enabledFlagIds` or `availableFlags`, and writing `auto` removes it.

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
on {device}" Now Playing line and queue subtitle (`CastTitleWithStatus`), the desktop mini-window
"Cast to Device" overflow entry, and the EQ/speed quick buttons (the desktop
bar keeps an empty slot for each so the transport stays centred), the EQ,
speed, crossfade and ReplayGain settings rows ("Not available while casting";
the ReplayGain coverage block is hidden), the Speed & Pitch and ReplayGain info
lines, mini-window Speed & Pitch (disabled, with the reason as its subtitle),
and seek bars and lyrics tap-to-seek. The phone mini-bar shows no casting content at all (no device line, no
connected icon or spinner and no cast button: the strip reads exactly as when
not casting; the picker opens from Now Playing), while every other `CastButton` (Now Playing, desktop bar) glows in
the accent while casting and never shows the device name next to it; the
tooltip and semantics still say "Casting to {device}" (Now Playing has no "Playing on" pill above the cover). `CastButton` is disabled with "This
station can't be cast" while an HLS or playlist station (or any station on iOS) plays and
nothing is cast.

Volume goes through `CastVolumeBuilder` (`cast_aware_volume_slider.dart`):
`CastAwareVolumeSlider` (every desktop volume slider) and the Now Playing
settings-sheet slider both use it. While casting it shows the receiver volume
and drives `setVolume` on the receiver, never the local player. A value just
set holds until the receiver reports a new volume or 2 s pass, so the slider
does not snap back. While connecting it shows the local volume, disabled; with
no receiver volume control the slider and mute button are disabled with
"Volume is set on {device}". `castRestoreVolumeProvider` keeps the pre-mute
level for all of them, lowered when the receiver is heard at a quieter one above
0 (also with no volume control on screen), and resets when casting ends or the
device changes.
Disabled controls show no percentage: the level is not known.

On Android the hardware volume keys drive the renderer while casting
(`bindRemoteVolumeKeys` in `casting_providers.dart`): with a volume-capable
renderer the media session reports remote playback (absolute, 0..100) through
`OutputSwitchingHandler.setRemoteVolume`, and a key press becomes
`setVolume` / `stepVolume` (the device's volume step). A fixed-volume renderer
leaves the keys on the phone. `UpnpCastController` writes one volume at a time
(`_pumpVolume`); what is asked for meanwhile, a level or key presses, becomes
the next write.

A press never counts from an assumed or stale level. Google Cast pushes its
level. A UPnP renderer has no volume events here and can be moved by its own
remote or another app, so it is read before every write; a press whose read
fails writes nothing, a level asked for (slider, mute) waits 300 ms for it at
most, or for the read a press before it already waits on (one that gets no
answer ends after 3 s, 6 s while the renderer's description is not cached). The
level it reports is not always where it is going (it lags, ramps, or rounds a
small step back), so one pure rule, `castVolumeBase` (`cast_volume_base.dart`),
picks the level that presses count from and the controls show:

- the level last written, for 5 s while the renderer reports a louder one, for
  2 s while it reports a quieter one, and as long as its report did not move at
  all and is within 0.1 (a coarse range);
- otherwise the reported level.

A press down also never counts from above the reported level. What cannot be
told apart mostly ends quieter: after its remote turned it up within 5 s of a
write, a press counts from the written level. Two cases end louder on a press
up, which counts from the written level although the remote was used: down
within 2 s of the write (looks like a ramp, or like the late echo of a quieter
level Navis wrote on the way), and to the very level reported before, within
0.1 (looks like a coarse range); a small turn down read in the first case lasts
the same way until the level moves again. A write that failed
(`RemoteTransport.setVolume` throws) is never the level: it is forgotten and
the renderer, Google Cast included, is asked where it is.

Between presses the level is read every 5 s and when the app resumes (plain
UPnP) or comes with the topology poll (a Sonos group); a read that a press or
write overlapped is dropped. A volume that cannot be read at connect (two tries)
leaves `capabilities.volume` false, with the slider disabled and the keys on the
phone, until a poll reads it. Unmute without a level to restore sets one step.
`cast_volume_simulation_test.dart` checks all this with random presses on
simulated renderers.

On Android 11+ the same state is also published as a system media route
(`AndroidCastRoute`, channel `com.navis.app/cast_route`; updated before the
session reports remote), so the system output chip shows the renderer's name
(Android 11+ stock SystemUI; OEM SystemUIs may differ) and the system volume
slider drives the renderer. The provider is `SELF_SCAN_ONLY`, so the system
binds it only while the app holds an active-scan `MediaRouter2` route callback,
registered for the length of a cast. The system dialog's Stop calls
`disconnect`; picking "This phone" there is unproven and not claimed. A
fixed-volume renderer publishes no route, and Android 10 and older keep the
generic label. iOS hardware volume keys do not drive a cast renderer (no public
API; not planned).

On phone, the glowing cast button is the only casting indicator and opens the
picker. In the wide grid the info chip has a "Playing on {device}" page; when
casting starts it jumps to that page, and a click or hold on the cell opens the
picker.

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

**Session keys.** A Cast session gets its own key: `mintSessionKey` names the
player `navis-cast-<8 hex>`, appends that NAME to a per-account record
(`navis.cast.api_key.<serverId>.session` in secure storage, a JSON list; the clone
store keeps it in memory) BEFORE creating the player, then logs in and creates it
with a fresh `nds_` key. It does not verify the key (a bad one shows up as a
receiver load failure) and returns null on any failure; the recorded name stays, so
a player whose create answer was lost is still found. `revokeSessionKey` deletes by
id and drops the name; offline, or when another account is active, the name stays
under its own account. `sweepSessionKeys(serverId)` logs in once, lists
`GET /api/player` (no server-side `name` filter is sent: the prefix is checked client-side, and a
body over 64 KB throws rather than reading as a shorter list; rows carry `id`, `name`, `userName`,
`hasApiKey`, never the key), deletes every own player whose name is recorded and
rewrites the record with the names that failed. It is false when it could not run
(signed out, another account active, offline, unreadable record) so the caller can
retry, and true with no request for an empty record. There is no in-memory live
set: the controller is rebuilt at sign-out and account change, so the session
phase must run the sweep once per run before its first mint. Sign-out runs
`revokeKey` and the sweep (each in its own try, through `CastApiKeyController`) while the password exists
(same 10 s cap); the actions of every controller over one store share one queue; then the
record is wiped with the other cast keys. A signed-in account is never switched in
place: changing account is a sign-out first, so a session key is revoked under its
own account or, when that fails, lost with the record and left on the server.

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

The device picker (`presentation/cast_device_picker.dart`, title "Cast to") has a plain header (handle, title,
close; no divider). While discovery scans a 16 dp spinner sits beside the title (no linear bar). While casting
there is no card: a flat current-device row leads the list (accent icon, device name, "Playing · {kind}", a
48 dp gear that opens Device Settings), the volume row sits directly under it (speaker, slider, %; a Sonos group
adds the group slider and a name/slider/leave row per room; a receiver with a fixed volume shows one dimmed
"Volume is set on {device}" row), then the "Other devices" label with the "This phone" row first (hand-back:
`disconnect()`; there is no Stop Casting button) and the devices. Every device row shows its kind ("Google Cast (Beta)" /
UPnP / "Sonos (Beta)", "Google Cast (Beta) · UPnP" for a merged row) joined with its extra subtitle (" · Added manually",
" · With Kitchen"); a Sonos room with UPnP off is dimmed and says why. Device Settings
of every device that is not plain UPnP starts with a beta note. Add by Address is the last row of the scrolling list (not a pinned footer) and expands inline.
A discovery block shows a status card: no Wi-Fi offers Settings on Android only (`openWifiSettings` on the
`com.navis.app/power` channel; iOS has no public Wi-Fi settings link), local network denied offers Settings
(`app-settings:`), multicast hidden offers Add, which opens the address field. Every block keeps the Add by
Address row. Tall containers (the `StatusCard` block and the beta note) use the card radius `lg`, never the
pill `control` radius. Device Settings' segmented controls draw the selected segment as an inset control-shaped
pill (Flutter clips each segment to a rectangle).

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
  `SetNextAVTransportURI` once the renderer plays the current track (a load that a later load or stop overtook, even
  while queued, sends no SetAVTransportURI or Play and never fails the transport; a load disposed mid-call sends
  no Play and no Stop, known risk: a renderer that auto-starts on SetAVTransportURI may keep playing after a disconnect
  during a slow load); a refusal
  (401/602, an empty readback, or an end-ignore after a readback confirmed the
  next 10 s or more before the end) stores `supports_set_next = false`, and the
  track after is then loaded by hand. A stall watchdog (10 s, 15 s after a load
  or advance; two recoveries, forgiven after 30 s of progress) re-sets the URI
  and seeks back; the third stall of a song that did play (or of a station) is `RemoteFailed` and hands playback back,
  of a song that never moved it is a refusal (see Unplayable songs).
  A station judged by nothing but PLAYING is also recovered when the relay
  served it no bytes for 15 s after PLAYING (the media server counts bytes per
  entry; no forgiveness until bytes move); a Stop is followed by a 1 s settle
  before the next SetURI/Play (gmrender fast-fails a quick re-cast); a
  hand-back records its Stop plus that settle, and a reconnect to the same
  renderer (UPnP or Sonos) waits for it (other devices never do).
- **DLNA response headers**: the proxy presenter gives every UPnP-served entry
  (file, rendered, live) `transferMode.dlna.org: Streaming` and a
  `contentFeatures.dlna.org` equal to the 4th `protocolInfo` field of that
  entry's DIDL (`dlnaFeatures` in `upnp/didl.dart`, set with
  `CastMediaSession.setDlnaFeatures`), on every 200 and 206, GET and HEAD. A
  Samsung renderer (G9, BE-21) ignores AVTransport Seek on a stream without
  them. Live carries `OP=00`; `plain_protocol_info` and art send neither.
- **GENA** (`data/upnp/gena_subscriber.dart`): SUBSCRIBE with the media
  server's callback URL, renewal at half the granted timeout, resync on a moved
  SID, stale and duplicate SEQs ignored, a NOTIFY that beats the SUBSCRIBE
  answer is held for 2 s. When GENA gives up, or the `poll_only` flag is set,
  polling alone drives the session (1 s while live, 5 s idle).
- **Unplayable songs** (all transports): one song the renderer cannot fetch or decode is skipped like local playback
  skips it (no notice, a log line `Remote cannot play ...: skip n/2`); the cast, the queue and the saved position stay.
  The transport raises `RemoteLoadRefused(token, kind)` while the renderer still answers: Cast LOAD_FAILED or IDLE ERROR,
  a UPnP rejection (or 501) of SetAVTransportURI or Play, an unrequested STOPPED, or a stall past the recoveries (about
  50 s), each only for an entry that never raised `RemoteStarted`. On UPnP that event needs PLAYING **and** a position
  that moved (PLAYING alone when the renderer reports no position): a renderer that got a 404 can say PLAYING at 0:00
  forever. The deck (`RemoteNavisPlayer`) first plays a rendered entry again as passthrough, then goes to the next song.
  Two songs in a row at most (`_maxSkips`, the local `_maxAutoFailovers`; a renderer that moves on by itself counts too);
  the third (a wedged renderer: after about 2.5 min), the last song of the queue and a station end the cast as
  `RemoteFailed` does, and the hand-back goes to the first song of that run at the position it was to start from (`handBackPoint`). A start or a user's pick
  resets the count, Repeat One tries the same song again up to the cap. A song that did start is never skipped; no answer,
  701, a lost link, another sender, and a stop while paused or found after the app returned to the foreground, before PLAYING was seen again (the song may have
  ended unseen; not one loaded since) keep the hand-back. Now playing, history and scrobbles wait for `RemoteStarted` or `RemoteEnded` (a song that
  ended while the app slept shows no start; UPnP raises `RemoteStarted` with that stop), so a skipped song is never counted.
  Known limit: Stop on a UPnP renderer within 1-2 s of a gapless change, before a moving position was seen, reads as
  unplayable and starts the next song.
- **Hand-back**: a failure, a lost media-server session or a takeover by
  another controller returns playback to the local deck at the last known
  position, paused, with one `HandedBackAfterFailure` notice. Sign-out stops the
  renderer (never after a takeover) and closes the server first. The app returning to the foreground
  calls `RemoteTransport.resume` (poll now, renew GENA, never a blind advance).
- **Quitting the desktop app** (`beforeExitProvider`: a window close that quits,
  macOS Quit and logout, an update's relaunch): after the playback save and any
  setting write still waiting on a debounce, the
  session ends as at sign-out, so the renderer gets its Stop before the local
  reload. A sign-out or exit that joins a plain hand-back already running
  sends that hand-back's Stop at once. The exit waits at most 2 s, shared by
  repeated requests; a controller nobody built is not built.
  A slow local reload can use up the cap: the Sonos play mode restore that
  follows it is then skipped. A Cast session key not yet revoked is swept at the
  next cast. A close that only hides the window keeps casting.
- **Tunables** (decision 10; measured against gmrender-resurrect, re-tuned on
  real hardware before the flag goes on): `_livePoll` 1 s, `_idlePoll` 5 s,
  `_stall` 10 s, `_stallAfterLoad` 15 s, `_maxRecoveries` 2,
  `_recoveryForgiven` 30 s, `_stopSettle` 1 s (`upnp_transport.dart`); the controller's stop cap
  (1 s), lock refresh (5 min) and lock release of a paused cast (12 min). SOAP calls are capped at 3 s except `SetAVTransportURI`, which UPnP renderers
  get 20 s (`rendererLoadTimeout`: a TV fetches the proxied URL before it answers; Sonos keeps 3 s). The deck caps
  control calls (play, pause, seek, setNext, stop) at 3 s and a load at 45 s (a backstop, logged), and a skip, stop or
  retry stops waiting for a running load at once; a play, pause, seek or setNext queued before it is dropped.
  A Play or Pause answered 701 (TRANSITIONING, e.g. a Samsung TV right after a skip's SetAVTransportURI) is resent
  every 0.5 s: up to 5 s for a load, track-end advance and recovery, 2 s from the call for a user play or pause (under the deck's
  3 s cap); other faults (501, 714) are not retried. A skip or stop ends the retry. Log: `UPnP 701 retried N times`.
- **Device settings** (Playback settings > Cast Devices): gapless, volume step,
  stream mode and the compatibility flags `poll_only`, `stop_before_load`,
  `plain_protocol_info`, `always_transcode_mp3`, `no_volume`.

## Google Cast wire layer

`lib/src/features/casting/data/googlecast/` holds the CASTV2 wire layer only (phase 4 C2); the session and transport
come later. `cast_message.dart` is a hand-written codec for the 7-field `CastMessage` protobuf (unknown fields skipped),
`castv2_channel.dart` frames it (4-byte length, 64 KiB cap: a larger header ends the stream with an error, an
undecodable body is skipped) behind the `CastChannel` seam and implements it over TLS, and `cast_receiver_channel.dart` /
`cast_media_channel.dart` build the JSON commands (audio metadata type 3, QUEUE_LOAD/INSERT/REMOVE/GET_ITEMS, SEEK with
`resumeState`, SET_PLAYBACK_RATE clamped to 0.5-2.0) and parse RECEIVER_STATUS, MEDIA_STATUS and errors without
throwing. The channel files are vendored from dart_cast 0.8.1 (MIT, (c) AbdelazizMahdy) and modified; the licence text is
`LICENSE-dart_cast` in that folder. Trust model: the TLS channel accepts any receiver certificate and skips device
authentication, so anyone on the LAN can impersonate a receiver, the same trust as UPnP. Golden frames in
`test/fixtures/casting/googlecast/` come from pychromecast's protoc output, not from Dart code.

## Google Cast discovery

`cast_discovery.dart` (phase 4 C5) finds receivers by mDNS (`_googlecast._tcp`) through `bonsoir` (Android NSD, Apple
Bonjour, Windows DNS-SD, Linux avahi over D-Bus) behind the `CastMdnsIo` seam, and adds receivers by address with a
CONNECT + GET_STATUS probe (3 s, port 8009 by default, local addresses only, no app launched). One `CastDevice(kind:
cast)` per TXT `id` (name `fn`; a Google Home group is a plain device); the location is a synthetic
`cast://<ipv4>:<port>`. Only IPv4 answers on a local address are kept, a `.local` name is resolved with a 2 s cap, and an
entry without `id` is dropped. A restart drops devices not re-found within 4 s; a manual device is kept, and an mDNS find at
its address replaces it. Failures are silent (an empty list, never a `CastDiscoveryBlock`). `UpnpCastController` merges the two
discoveries (UPnP `block` only) and drives the Cast side unawaited, so Cast never delays UPnP; a manual add runs and awaits both probes
(each capped at 3 s). UPnP wins unless it found no renderer, then a Cast receiver answering is `ok`; a receiver answering
both on the same host adds both entries (the list merges them into one row, below), and every new entry is remembered with
its own location (`cast://` for Cast). mDNS finds on loopback or link-local addresses are refused unless a clone diagnostics build
sets the loopback flag (`castAllowsLoopbackCast`, like `allowLoopbackSonos`). A manual probe of a device a restart has not
re-found yet keeps it, and a browse error after a restart drops the devices not re-found.

### One row for a TV with Google Cast and UPnP (BE-26)

The `discovery` getter (`mergeDualDevices`) merges one plain UPnP renderer and one non-group Cast receiver that are the only
ones of their kind on the same IPv4 host into a single row: the Cast entry, with the UPnP one as `CastDevice.alt`
(`alt.alt` is always null; `matches(id)` tests either id). Sonos rooms, Cast groups, rooms needing the user, two of a kind
on a host and IPv6 locations never merge. Entries alone on their host carry the host as `mergeKey`, so `rowKey` (the
picker's key and the prefer-alt memory) stays the same when one side expires and returns while `id` changes. Ceiling:
keying on the host only, so a PC running both a Cast receiver and a DLNA app merges, and a multi-NIC TV announcing
different IPs per protocol stays two rows. Names are not compared.

`connect` accepts either id and resolves it from the per-protocol lists. The Cast id tries Cast first and falls back to
UPnP inside the same attempt (same `_gen`, status stays `connecting`, no hand-back, no notice, one WARNING with the Cast
leg's duration) only when the receiver was unreachable: dial refused/handshake/timeout, launch timeout or request
timeout. Any other failure (refused launch, key or proxy errors, an external takeover) behaves as for a plain device, and
an explicit UPnP id never falls back. After the Cast leg failed and the UPnP leg reached casting, the row
connects over UPnP first for 10 minutes (in memory; a UPnP failure clears it). After `casting`, a loss is a hand-back as
before: the protocol never switches mid-session. `session.device` is the entry actually connected (its id and kind), with the row's name and the other entry as `alt`.
Settings and `remember` stay per transport id. Diagnostics list `alt: {id, kind}` per device.

The picker keys a row by `rowKey` and labels a merged row "Google Cast (Beta) · UPnP" (`castDeviceKindLabel`: Cast first) as its
subtitle, and in its semantics label and the current-device row. Known Devices stay one row per transport
id, each with its protocol as subtitle ("UPnP · Added manually" for a manual entry), so the two entries of a dual TV tell apart.

Platform notes: Linux needs the avahi daemon (packages recommend it; without it only manual add works); Windows needs
Windows 10 19H1 or newer; iOS and macOS declare `NSBonjourServices` = `_googlecast._tcp` and the local-network
permission; Android needs nothing new (INTERNET and the multicast permission are already declared).

## Google Cast receiver session

`cast_receiver_session.dart` (phase 4 C3) owns one connection to one receiver and its app session; media commands and the
queue sit above it. `open()` dials, sends CONNECT to `receiver-0`, the first PING (before LAUNCH), then GET_STATUS, and
either joins the remembered session (Default Media Receiver `CC1AD845` still running: no LAUNCH) or LAUNCHes with a 10 s
timeout (`CastLaunchTimeout`; LAUNCH_ERROR is `CastLaunchFailed` at once, a status without the app just keeps waiting for
a reply or broadcast that lists it), then CONNECTs to the app's `transportId`. A failed transport CONNECT send fails `open()`
and makes a re-dial retry, so `rejoined` never reports a dead link; `dispose()` during the first dial closes the late
channel and `open()` throws `CastSessionClosed`. PING goes out every 5 s, a
PING is answered with PONG and any inbound frame counts as life; 15 s of silence, a closed or broken socket, or a send
that returns false start the one shared `reconnect()`: a silent re-dial at 0.5/1/2 s within a 10 s budget that rejoins
**our sessionId only** (`rejoined`) and never sends LAUNCH, which would wake a sleeping TV. A re-dial that finds no app
reports `appClosed`, another app `takenOver`, a spent budget `lost` (once); pending requests fail with
`CastConnectionLost`. The receiver's idle screen (an app with `isIdleScreen`, e.g. Backdrop `E8C28D3C`) counts as no app,
so our app exiting to it is `appClosed`, not `takenOver`. `request(namespace, payload, {destination})` is the shared
request/reply helper for the media layer (C4b): it adds the `requestId`, defaults the destination to the app transport
(`receiver-0` for the receiver namespace), times out after 5 s and fails with `CastConnectionLost` on link loss, through
the same pending map as the session's own requests; `sendMedia` stays fire-and-forget. `events` also carries `volume` changes (`controlType` `fixed` is kept on the value). `setVolume()` returns false
on INVALID_REQUEST or no answer. `stopApp()` returns true only when it sent receiver STOP: it waits for a running
reconnect, checks that the GET_STATUS reply lists our session, then ends the session quietly (no `appClosed`, watchdogs
stopped). A failed open sends no CLOSE and an app that starts after the launch timeout is left running; so is one that starts after a hand-back overtook the LAUNCH (`stopApp` is a no-op before a session id exists), which may leave an idle receiver app. `dispose()` leaves no timer, event or open socket.

### Navis receiver app and the silent fallback

The session takes an `appId` (default: the Default Media Receiver) and an optional `requiredNamespace`. For a custom app
the launch only counts as done once RECEIVER_STATUS lists the app **with** that namespace
(`urn:x-cast:com.porthorion.navis`, parsed from `applications[].namespaces[].name`): a receiver page that has not started
yet is not ready. A remembered session is joined only when it is the same app (and namespace).

The app id comes from `--dart-define=NAVIS_CAST_RECEIVER_APP_ID` (`AppConstants.castReceiverAppId`), set from
`tool/release.env` by `tool/release.sh` and `tool/dev_app.sh` (so `tool/dev_release.sh`) for every build they make: the
local builds, the remote Linux and Windows builders (`--cast-receiver-app-id`, validated as `[A-Za-z0-9_-]*` because it
is interpolated into the remote command) and `dev_app.sh linux-release`. Unset or empty is never passed, and `release.sh`
warns on a stable build without it. The value is trimmed where it is used, so a stray `\r` or space from `release.env`
does not count as set. **Empty (the default, and every fork) launches the Default Media Receiver exactly as before.**
`UpnpCastController._openCastSession` opens the Navis receiver first when the define is set, then falls back silently:

| Custom attempt | Result |
|---|---|
| ready | casting on the Navis receiver |
| `CastLaunchFailed` (LAUNCH_ERROR; an unpublished id on an unregistered device is expected to answer this, **not yet verified on a device**) | Default Media Receiver; device latched for the app run, whatever the reason |
| `CastLaunchTimeout` (10 s) with the app listed but without the namespace (hosting down, page broken) | best-effort STOP of that app session, then the Default Media Receiver; device latched for 30 minutes |
| `CastLaunchTimeout` with the app never listed | unreachable: today's UPnP fallback, no retry |
| unreachable (`SocketException`, handshake or request timeout) or an overtaken open | today's mapping; no latch |

Worst case before the UPnP fallback: ~25 s, only when the custom page is listed but never ready (10 s) and the Default
Media Receiver also times out (up to 5 s for the STOP reply, then 10 s); a first connect only, the latch skips the custom
attempt afterwards. A cancel during attempt one can leave the Navis splash on the TV (`stopApp` is a no-op before a session
id exists), as the Default Media Receiver does today.

A latched device launches the Default Media Receiver directly. The fallback logs at info and raises no notice. Each
attempt's session goes into `_castSession` before its first await, so a hand-back during the second attempt disposes it.

The receiver page is built separately and hosted on the project's download bucket.

### Live radio titles and art on the Navis receiver

A station is relayed by the phone's proxy, which strips ICY metadata, so the Default Media Receiver can only show the
station name. On the Navis receiver the phone pushes the title and art it already shows. There is no second metadata
pipeline: the source is the audio handler's current `MediaItem` (`isRadio`), which merges ICY (relayed from the proxy to
the cast deck, which feeds `RadioMetadataService`) and AzuraCast polling, and drops art the radio-artwork integration
policy refuses. `casting_providers.dart` hands the controller that item stream (`radioNowPlaying`) and the policy-checked
art file (`radioArt`, the shared `guardedSystemArtworkLoaderProvider`).

- **Message:** on `urn:x-cast:com.porthorion.navis`, JSON, no request id (the page never answers):
  `{"v":1,"type":"NOW_PLAYING","contentId":..., "title":..., "artist":..., "imageUrl":...}`. Null fields are omitted. The
  receiver applies it only when `contentId` equals its current item's, so a stale or foreign message is ignored.
- **When:** only for a live (station) entry on a session that runs the Navis app with the namespace
  (`CastReceiverSession.runsNavisReceiver`); never to the Default Media Receiver, never for songs. `CastTransport` sends
  with the exact served `contentId` of the LOAD, once the load is acknowledged (a title that arrives while the receiver
  still loads, for example the first one after a station switch, is held and sent at the ack), on each change, and again
  after a silent rejoin (pushes during the link loss were dropped). Each message carries the station's `MediaItem.id` and
  goes out only while that station is the held entry, so a title never leaves under another station's `contentId`; a
  switch drops the old station's held title. Identical repeats are dropped. A non-station item clears the held title.
- **Art:** the controller serves the art file through the phone proxy (`registerArt`), so the TV loads it from the same
  LAN origin as a track cover and the URL is always `http(s)`. Only `http(s)` art is fetched, at most 3 s; a refused,
  failed or slow fetch sends the text without art. The previous art URL is unregistered when it changes. A fetch that
  returns after a newer title or after the hand-back registers and sends nothing (the generation is checked right after
  the fetch), and a failing registration only drops the art; the media session closing at hand-back releases the rest.
  The receiver keeps its previous image when a message carries none.
- **Stops:** the subscription is cancelled at hand-back and when a Cast attempt is released, and the transport sends
  nothing once disposed or failed.

## Google Cast queue reducer

`cast_queue_reducer.dart` (phase 4 C4a) is the pure advance state machine the Cast transport drives,
**one reducer per transport** (same nonce, kept across a silent rejoin: the app session is the same and the ids keep
growing). Inputs: `onStatus` (every MEDIA_STATUS broadcast), `onStatusReply` (the reply to every media
GET_STATUS the transport sent, its own asks and the 5 s poll alike), `onItems` (the QUEUE_GET_ITEMS answer, an empty list
when it was refused or timed out) and `onError`. Outputs are `RemoteTransportEvent`s plus requests (`CastRequestItems`,
`CastRequestStatus`, `CastNextIgnored`), with no I/O or timers; it never throws. The transport reports its own commands
first (`loaded` with the command's `requestId`, `nextInserted`, `nextRemoved`, `stopped`). Ownership is three-valued
(`customData.s` equals the session nonce, or the item's `contentId` is one we sent: ours; otherwise foreign; or unknown).
Only a foreign item, an IDLE `CANCELLED` or a stop of the session is a takeover; a status that cannot be judged requests
the items and never hands back, and an item the receiver still cannot name is assumed ours.

- **Superseding:** after `loaded`, every status at or below the highest `mediaSessionId` seen before it belongs to the old
  media and is dropped; nothing (takeover, end, failure, state, position) counts until a status carrying this load's items
  is adopted (`loadAcknowledged`). A `LOAD_FAILED` fails the load by `requestId`, unless it names the queued next, which
  reports IDLE ERROR once it is current. A failure of an entry that never played is `RemoteLoadRefused` (once per
  token, not terminal), of one that did `RemoteFailed`.
- **Advance:** a flip to the queued next, or to a next a newer `setNext` replaced (up to `replacedNextCap`), advances once;
  INTERRUPTED and LOAD_CANCELLED caused by our own load are ignored.
- **FINISHED asks first:** a churning receiver reports IDLE FINISHED before it flips, so with a next (or a replaced next)
  queued, or a flip in the same status, the reducer asks for a GET_STATUS and the reply decides once: a flip in it cancels
  the finish, a still-IDLE (or empty) reply means the next was ignored (`CastNextIgnored`), with nothing queued the queue
  ended (`RemoteEnded`).

C4b contract: `session.request` mints its own request id, so read `session.ids.last` right after it returns (no `await`
in between) and pass that id to `loaded(requestId:)` and to the GET_STATUS skip set; a request that failed before minting
(not joined) must not call `loaded`. Every re-send mints a new id and calls `loaded` again. Feed the pre-load GET_STATUS
reply before the first `loaded`, route GET_STATUS replies to `onStatusReply`, call `onItems(const [])` when
QUEUE_GET_ITEMS is refused or times out (not when the link is lost), and keep the reducer across a rejoin.

## Google Cast transport

`cast_transport.dart` (phase 4 C4b) is the `RemoteTransport` over an **already opened** `CastReceiverSession`; the
controller owns the session (the transport never disposes it or stops the app) and passes a random session nonce, the
shared `UpnpPresenter`, `unregister` and the stored `supportsSetNext` (false = per-track `LOAD` from the start).

- **One feed path:** every MEDIA_STATUS and error from `mediaInbound` goes to the reducer; replies to our own media
  GET_STATUS skip it (their request ids are remembered) and reach it as `onStatusReply`; ITEMS replies only through the
  QUEUE_GET_ITEMS request. An empty answer is fed only on a request timeout or a refusal, never on a lost link (with a
  FINISHED pending that would reload or hand back after a Wi-Fi blip): the rejoin's GET_STATUS asks again.
- **Load:** `QUEUE_LOAD [current, next]` (`startIndex 0`, no top-level autoplay, per-item `autoplay`, `customData {navis,
  s}`, metadata type 3, contentType pinned by the served extension). `load` returns on the first BUFFERING of the new
  items (usually before the reply); LOAD_FAILED refuses it (`RemoteLoadRefused`; no
  `setNext` is sent until the next `load`), and with no acknowledgement after 10 s one GET_STATUS decides
  between success and `RemoteFailed`. The first load asks GET_STATUS first so the old media's ids are stale.
- **Deck:** a stop or skip reaches the transport at once, not after a slow load (see the UPnP tunables above).
- **Latest wins:** `load` bumps a generation at call time; a lane op of an older generation sends nothing. A command
  failing with `CastConnectionLost` waits for the session's own rejoin (budget + 1 s, never a forced re-dial) and is sent
  once more if still current, never when the receiver already acknowledged the load.
- **Refusals:** INVALID_REQUEST means GET_STATUS, then the rebuilt command once. QUEUE_LOAD refused twice falls back to
  per-track `LOAD` (the reducer still maps the next, so FINISHED reloads it by hand) and persists
  `supportsSetNext = false`; refused INSERT or REMOVE twice switches the session to per-track `LOAD` the same way,
  without persisting (a refused INSERT first tries one REMOVE of the old next; a receiver that refuses both keeps
  playing it, a known limit).
- **setNext:** INSERT before the old next, then one REMOVE of every item except the current and the new next (from the
  INSERT reply). An advance clears the next, like the reducer and the player (which re-issues `setNext` after it).
  An old next whose item id is unknown (its reply was lost) is left queued. After the first terminal event
  (`RemoteFailed` or a takeover) the transport is silent. Live pause is a media STOP (only its own IDLE CANCELLED is
  ignored, a foreign load still hands back) and play reloads the entry; polling is a GET_STATUS every 5 s while playing or
  transitioning.

## Track metadata and cover art

Metadata is resolved when a track is presented, never at queue build, so the
playback source order is untouched. Both are best effort: any miss leaves the
load exactly as before.

- **Track fields** (`TrackMeta`, `UpnpPresentation.meta`): `libraryTrackMeta`
  (`casting_providers.dart`) reads the song and its album from the library by
  `MediaItem.id`. Zero or negative numbers and an empty album artist count as
  unknown, only the first genre is kept. A song with no row (an external track,
  or a re-id'd song whose queue id is stale) gives null; a missing album row
  only drops the album fields. `resolveTrackMeta` caps the lookup at 1 s and
  turns any error or stall into null; the proxy presenter runs it beside the
  cover lookup so the two never add up inside the serialized load. Stations
  (Cast, UPnP and Sonos) present `meta: null`.

  | Field | Source | Google Cast `MusicTrackMetadata` | UPnP DIDL |
  |---|---|---|---|
  | album artist | `albums.artistName` | `albumArtist` | `upnp:artist role="AlbumArtist"` (only when it differs from the track artist) |
  | track number | `songs.track` | `trackNumber` | `upnp:originalTrackNumber` |
  | disc number | `songs.discNumber` | `discNumber` | no standard element |
  | year | `albums.year` | `releaseDate` (`'YYYY'`) | `dc:date` (`YYYY-01-01`) |
  | genre | `songs.genres[0]` | not sent | `upnp:genre` |

  Composer is not synced, so it is never sent.
- **Lean-DIDL retry (UPnP and Sonos):** `buildTrackDidl(meta:)` inserts the four
  elements after `upnp:album`; without `meta` the DIDL is byte-identical to
  before, and stations never carry them. A renderer that cannot parse the
  richer DIDL answers a SOAP fault, so `UpnpTransport._withLeanRetry` (used by
  `SetAVTransportURI`, the manual-advance load and `SetNextAVTransportURI`)
  retries a `rejected` answer once with `leanDidl` (the same DIDL without the
  four elements). If the lean call works, the session stays lean; if it is
  rejected too the DIDL was not the cause, so retries stop for the session and
  the original error takes the usual path (rendered-WAV refusal, load failure,
  or SetNext disabled). Timeouts and IO errors never retry, nor does a disposed transport or a superseded load. It is silent: no
  notice. Sonos goes through the same transport, so one retry covers it (a
  Sonos SetNext behind a station is rejected by design and costs one extra
  local throw before it latches the retry off).
- **Cover size:** direct mode signs the cover at 1200 px for both protocols
  (`coverArtUrl` in `casting_providers.dart`). In proxy mode `castArt` first
  fetches `<coverArtId>@1200` (the variant key misses the permanent-artwork
  index, so it comes from the server) within 1.5 s, then falls back to the
  usual cover (permanent download art at 768 px, else the 512 px cache) within
  2 s. A cold 1200 fetch keeps running and warms the cache for the next track,
  so the first track of an album on a slow server may still show the smaller
  cover. Cast sends one image without `width`/`height`; UPnP sends one
  `albumArtURI`.
- **No receiver repeat:** `QUEUE_LOAD` always sends `repeatMode: REPEAT_OFF`.
  The deck owns looping (loop-one re-queues the current track), so a receiver
  `REPEAT_*` would loop on top of it and replay a stale two-item window once the
  phone leaves.
- **Not on the TV:** live ICY song titles and radio art (the Default Media
  Receiver has no metadata-only update).

## Google Cast sessions

`UpnpCastController.connect` dispatches a `CastDeviceKind.cast` device to `_connectCast` right after the settings read,
inside the shared prologue and catch arms (phase 4 C6b-C). It reuses `_openHost` (the relay host, `cast://ip:port`
parses as the renderer address), `UpnpSourceBridge(cast: true, sink: castSinkProtocols)`, a `CastReceiverSession` dialled
through `CastDiscovery.dial(location)` (the manual probe's seam), a `CastTransport` and `_goLive` (seek on, gapless,
speed on, volume off for now). Speed (C7): `CastTransport` alone implements `RemoteRateControl`; `RemoteNavisPlayer` clamps to
0.5-2x (`RemoteRateControl.clamp`), sends SET_PLAYBACK_RATE behind the load gate, re-sends it (at most twice) when a status reports
another rate, and scales its position extrapolation, re-anchored on every change. A refusal or a status without the PLAYBACK_RATE bit
(8192) latches speed off silently (`RemoteRateChanged(1)`), and `_syncCapabilities` copies that into the session so the UI hides speed.
The handler sends remote decks speed only with `capabilities.speed`, never pitch; radio stays 1x; hand-back restores local speed and pitch. `_resolveMode(cast: true)` picks the mode: `directToken` is `directApiKey` (the account token never
goes to a Cast device), which first mints a dedicated session key (after the launch sweep, once per account and run, and never while a
connect or session holds its key; a sweep that is still pending after 2 s no longer holds the mint: the key side queues both per server), else uses the stored
key if it still verifies, else falls back to the proxy (no `ApiKeyNeeded`, no abort). A proxy item is never a credential;
notices (`FirstCastKeyDirect`, `CastKeepAppOpen` on iOS, `DirectTokenRefused` once per device per run) follow go-live.
The hand-back revokes the session key after the receiver STOP (never awaited, not even at sign-out). No key is minted
while a sign-out is in progress (`sessionTransitionProvider` not idle): the cast falls back to the stored key or the proxy.
The session close inside the STOP chain is capped at 2 s and a reconnect waits at most 8 s for the old chain. A station
is checked after the mint: in direct mode a playing station mints a key, then refuses (`StationNotCastable`) and revokes
it (accepted: one extra create and delete).

- **One teardown path:** the session goes into `_castSession` right after an overtaken check with no await between, so
  an overtaking hand-back or `dispose` always releases it; `_release` clears the field.
- **Hand-back:** after the media STOP, one owned chain `stopApp()` then `dispose()` (`_stopAppThenDispose`): the hand-back
  waits for it at most `_stopCap`, but the chain runs on up to 5 s, so a slow status check or a rejoin in flight still
  gets its STOP before the session is disposed. `stopApp` checks the receiver still shows our app, which does not
  protect a foreign LOAD into the shared Default Media Receiver session: that case is caught by the takeover event, and
  a takeover (another sender's, also while the connect is still going) skips both STOPs, silently. The UPnP reducer's
  `ownContent` takeover (the renderer plays one of our own evicted or already-played URIs) is not another sender's:
  its STOP still goes out. Sign-out runs both STOPs before the
  paused switch back to the local deck. `RemoteFailed` (ack timeout) goes silent in the transport, so the app STOP is
  what ends a late-starting load.

## Google Cast (beta)

User-facing facts of the Cast path; the sections above hold the mechanics. Cast ships as beta: it is proven against the
CASTV2 receiver emulator and pychromecast-derived golden frames, not against hardware. The emulator does not model real
firmware or codecs (its strict receiver is a 48 kHz FLAC model with no ALAC or Opus, chosen by us), LIVE bodies, device
authentication, split-DNS or Cloudflare direct mode, real idle timeouts, speaker groups or extra senders. The hardware matrix rows G1-G13
(Chromecast with Google TV, Nest speakers, speaker groups, TVs with Chromecast built-in, 20-track gaps, ALAC and 24/192,
extra senders, idle timeouts, a killed app, iOS while locked, radio, direct mode behind split-DNS or Cloudflare,
`mediaSessionId` churn) have no results yet, so per-model codecs, gaps, real idle timeouts, pitch at speed and TV quirks
are unproven.

- **Formats.** The receiver gets the original for FLAC, MP3, MP4/M4A, AAC and WAV (`castSinkProtocols`
  in `upnp_cast_controller.dart`; Ogg too, but only for live stations, whose type is probed once)
  and MP3 for everything else (`matchFormat`, `data/upnp/format_match.dart`).
  `castNeedsMp3` forces MP3 for Opus, Vorbis/Ogg, ALAC and any rate above 96 kHz; Subsonic reports ALAC as m4a,
  so an m4a above 400 kbps counts as ALAC. Why (the design assumption, unproven until G1/G4): the Default Media Receiver
  decodes only that list, and a refused item ends in `LOAD_FAILED`. Bit depth never reaches the mapper, so above 24-bit is not detected.
- **Direct mode.** The account token never goes to a Cast receiver: `directToken` becomes `directApiKey` for Cast
  (`_resolveMode(cast: true)`), which mints a dedicated `navis-cast-` session key, else uses the stored key if it
  verifies, else falls back to the proxy. A device set to a direct mode that ends on the proxy gets `DirectTokenRefused`
  once per device per run. On iOS a `proxy` setting is promoted to `directApiKey`, so iOS normally casts direct with a key;
  only when no key can be minted or verified does it end on the proxy, where it gets `CastKeepAppOpen` (never
  `DirectTokenRefused`): the relay lives in the app, so playback stops once the app is suspended. There is no "iOS without a key gets no Cast" abort; that abort is UPnP only
  (`_DirectAborted`).
- **URL visibility.** Any sender on the LAN can read the receiver's current media URL: the `contentId` of every queued
  item (`cast_transport.dart`, `contentId: media.url`) and the art URLs. In proxy mode it is a relay path with no server credential, only a per-session relay token that dies with the relay; in key
  mode it carries the session `apiKey=`, which is revocable and revoked at hand-back.
- **No device authentication.** The TLS channel accepts any receiver certificate and sends no `deviceauth` challenge
  (`onBadCertificate` in `castv2_channel.dart`), so a LAN host can impersonate a receiver, the same trust model as UPnP.
- **Speed 0.5-2x.** `SET_PLAYBACK_RATE` is clamped to 0.5-2.0 and pitch is never sent (`cast_media_channel.dart`).
  The session starts with `speed: true` (`_connectCast`); a refusal, or a status whose
  `supportedMediaCommands` lacks the PLAYBACK_RATE bit 8192, latches speed off silently (`_checkRate` in `cast_transport.dart`, `canSetRate` in
  `cast_media_channel.dart`) and the UI hides it. A receiver with fixed volume (`controlType fixed`) hides volume the
  same way (`_connectCast`, `_onCastEvent`).
- **Silent hand-back.** Another sender's load, our app closing or the receiver going idle (its idle screen counts as no
  app) becomes `RemoteExternalTakeover` (`CastTakenOver`/`CastAppClosed` in `cast_transport.dart`): the session goes back to the phone paused at the
  position, with no notice and no STOP of the other sender's media (`_onTransportEvent` in `upnp_cast_controller.dart`).
  `RemoteFailed` (load timeout, link lost past the reconnect budget, a rejoin to a different transport) hands back with a notice.
- **Radio.** Stations go through the relay as `LIVE` streams with no duration (`streamType` in `cast_transport.dart`) and ICY titles
  reach the app; HLS and unusable playlists stay local (`StationNotCastable`) and direct
  mode never casts a station. FLAC and Ogg stations go LIVE with their real type: the presenter
  probes the origin `Content-Type` once (`probeLiveType`, 5 s, one extra GET) and
  sends `audio/flac` or `audio/ogg` (`castSinkProtocols` has both); MP3, AAC and
  unknown types stay `audio/mpeg`. Icecast Ogg/FLAC rarely sends `icy-metaint`, so
  those stations show no ICY titles, and a chained Ogg may stop at a song boundary
  (live stop, normal hand-back).
- **Vendored code.** `castv2_channel.dart`, `cast_message.dart`, `cast_receiver_channel.dart` and
  `cast_media_channel.dart` are adapted from dart_cast 0.8.1 (MIT, copyright (c) 2026 AbdelazizMahdy); the notice is
  `lib/src/features/casting/data/googlecast/LICENSE-dart_cast`. The protobuf codec is hand-written; no protobuf package.

## Sonos

Beta, help us test: Sonos is built against Sonos's public UPnP documentation, SoCo's
behaviour and a software emulator, not against speakers (no hardware was bought).
It stays a beta until the matrix below has real results. Sonos shares the whole UPnP
stack: `SonosRendererClient` (`data/sonos/sonos_renderer_client.dart`) implements
`RendererClient`, so `UpnpTransport`, the advance reducer and the media server are
unchanged. The controller adds a topology poll (`GetZoneGroupState` on the session's
coordinator every 5 s while casting) and the media server's peer set (every visible
member of the group may fetch a track right after a hand-over).

- **Device = room.** One device per visible room; connecting to any room casts to
  its whole group through the coordinator. "Just this room" is `leaveGroup`, then
  connect. Subs, surrounds, bonded channels and bridges are never listed.
- **Two-slot queue.** Navis stays the queue owner; the speaker holds exactly the
  current and the next track (`AddURIToQueue`, `RemoveTrackRangeFromQueue`,
  `Seek(TRACK_NR)`), which gives Sonos-native gapless. The reducer contract needs
  it: the client must report plain current/next HTTP URLs and `Track` positions,
  and an old queue left on the speaker would let a Previous land on a track the
  reducer has already passed. The group's previous Sonos queue is replaced, not
  restored. `SetNextAVTransportURI` is not used.
- **Coordinator follow** lives in the client: a member fault, an unrequested stop
  or a `Track` jump refreshes the topology and, when our queue now plays on another
  coordinator, the session moves there (`coordinatorChanges` counts it).
- **Join, leave, delegate.** `joinGroup` points the room at the coordinator
  (`x-rincon:RINCON_...`); `leaveGroup` makes a member standalone. When the
  coordinator leaves, the coordinator role is delegated (`RejoinGroup` 0) so the
  others keep playing. Whether the queue follows the new coordinator or stays
  behind is unproven on hardware (H3); the client handles both.
- **Volume.** The session volume is the group volume (`GroupRenderingControl`
  on the coordinator; each set takes a `SnapshotGroupVolume` first so the rooms
  keep their proportions, skipped while a drag goes on and the last set is under
  3 s old); each room has its own `RenderingControl` volume (`session.members`). A
  room reporting `GetOutputFixed` has no adjustable volume, nor has a room whose
  volume was never read, until a poll reads it. Speaker play mode and
  crossfade are set to normal/off at connect and written back on hand-back.
- **Radio.** A station is sent as `x-rincon-mp3radio://host:port/path` pointing
  at the relay with a broadcast DIDL item. Only MP3 and AAC stations work: the
  presenter probes the origin type first and the broadcast DIDL refuses FLAC and
  Ogg (`StationNotCastable`), unregistering the relay, so the station stays local.
  Pause is stop.
- **Format gate** (`sonosNeedsMp3`, from the song row, not the file): above
  48 kHz, an unknown sample rate on a lossless file, Opus, or any lossless file on
  an S1 room is played as MP3 instead; other originals pass through the proxy with
  their real length.
- **Credentials.** Direct mode with the account token is refused for Sonos (it
  logs the URLs it plays): the session uses the proxy and shows
  `SonosDirectTokenRefused` once per device. Direct mode with an API key is allowed.
  A room with UPnP switched off in the Sonos app (Privacy) is listed with
  `CastDeviceIssue.upnpDisabled` and one `SonosUpnpDisabled` notice.
- **Known gaps:** the bit depth of a song never reaches the
  gate, so S1 converts all lossless files and S2 trusts the sample rate; a
  Sonos transcode asks Navidrome for an estimated `Content-Length`
  (`estimateContentLength=true`, capped at `maxBitRate=320`; other renderers
  keep the chunked answer), and the real body is shorter than the estimate, so
  whether a real speaker accepts that is the open hardware check (H6, a
  temp file with the exact length is the fallback); the seek bar
  stays enabled on a transcoded track although seeks there are ignored; the
  cover goes out as `albumArtURI` (see "Track metadata and cover art"); and a
  regroup made in the Sonos app right after a load can leave the session
  casting while nothing plays (transport state is read from the old
  coordinator).

### Testing on real speakers

If you own a Sonos, you can close the gaps above. Cast with Sonos on a normal
network, note which of these worked, then open Settings > About > Save Recent Logs
and send us the file with your results (the existing redacted export; it holds the
UI isolate's info, warning and error lines, so casting failures are in it but
`debug` detail is not: say what you did and when). Report each as works, partly
works (what happened) or fails:

- H1 S2 speaker, UPnP on: discovery, topology, FLAC 16/44 and 24/48 through the
  proxy, DIDL and cover art.
- H2 UPnP off: what port 1400 answers.
- H3 group of 2 to 3: the fault code a member gives, removing the coordinator
  mid-play (does the queue follow?), group versus room volume.
- H4 stereo pair and a soundbar with sub and surrounds.
- H5 20 tracks: gaps across FLAC tracks and sample rates, skip, seek.
- H6 an estimated-length MP3 plays to the end and the speaker sends Range.
- H7 a 24/96 FLAC is refused and the MP3 fallback plays.
- H8 an S1 device, if you have one.
- H9 the Sonos app edits the queue mid-play.
- H10 the phone sleeps or the app is killed.
- H11 radio, MP3 and AAC, with ICY titles.
- H12 the speaker's own next, previous and pause; the queue head while playing.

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
served from disk with no network; a `content:` `UriAudioSource` (an Android
SAF permanent download) is served with the same ranges and no copy on disk
through the `permanent_download_playback` plugin (`length`/`read`, kind
`content`; a lost grant or deleted document cuts that response like a deleted
file); an http(s) `UriAudioSource` is relayed
upstream (credentials stay on the device, app User-Agent; every cold request is
a new upstream fetch); `LockCachingAudioSource` and `LockCacheFollowerSource` would go
through their writer, but a remote deck never queues one: on mobile, where the
resolver builds a lock-cached stream, `_prepareSingleItem` gives the remote deck
the tagged stream URI instead (`asClonedAudioSource(tag:)`; a bare writer has
no `MediaItem` tag, so its format is unknown and it has no MP3 fallback), so a
song not yet cached is relayed upstream and does not fill the rolling cache.
`UpnpTransport` treats a next it cannot present as no next (the current plays
alone, no gapless to it); a current it cannot present still fails the load. On desktop the resolver returns `directStream` with a sidecar download:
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
close, or 12 minutes without play (below), releases it: the audio_service engine is cached, so a cast outlives the
activity and `cleanUpFlutterEngine` drops only the discovery multicast lock. The CPU wake lock times out after 10
minutes and every `acquireCastWifiLock` call re-arms it, so the controller
re-acquires every 5 min while casting (B7a). `_syncLocks` ties that to play state: a proxied cast that sits paused (a paused station too) or
ended for `_unlockAfter` (12 min in one go) stops the refresh and calls `releaseLocks` (`onSessionClosed`); the cast, the
notification and the volume keys stay. Play on the phone or in the notification, and a PLAYING or TRANSITIONING report,
take the locks again at once. A play from the renderer's own remote after the release is seen only when the network or the user wakes the phone,
hence the long grace; until then its proxied stream may stall. A playing or buffering cast never lets go. Process death frees all of them. The manifest adds only `ACCESS_WIFI_STATE`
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
| `GET /v1/cast/state` | none | `{session: {status, deviceId, streamMode, volume, group, capabilities}, scanning, block, devices: [{id, name, kind, manual, group, issue}], transport, notices}`; `session.group` is null unless the device is a Sonos room, else `{id, coordinatorId, members: [{id, volume, fixed}]}`; `capabilities` has every `CastCapabilities` flag by name (incl. `rendered`, `renderable`, `applyNow`); `devices[].group` is `{coordinatorId, memberIds}` or null and `issue` a `CastDeviceIssue` name or null; `notices` is the last 50 notice class names, oldest first; `transport` is null when idle or with the fake, else `{advances, watchdogRecoveries, polls, notifies, wrongPeerDrops, setNextSupported, coordinatorChanges, topologyPolls}` |
| `POST /v1/cast/discover` | none, or `{address}` | starts discovery, same body as state; with `address` a manual add comes first and never connects (409 `{error: <ManualDeviceResult name>}` when it fails) |
| `POST /v1/cast/connect` | `{deviceId}` or `{address}`, optional `advertiseHost` | `address` is a manual add first (`deviceId` wins when both are given); `advertiseHost` applies to this connect only; 400 bad body, 404 unknown device, 409 `{error: <ManualDeviceResult name>}` when the add fails; else state after the connect |
| `POST /v1/cast/disconnect` | none | hand-back, same body as state |
| `POST /v1/cast/debug` | `{action: dropNotify, enabled?}` or `{action: revokeCurrent}` | `dropNotify` makes GENA ignore NOTIFYs until `enabled: false`; `revokeCurrent` unregisters the current and queued next entries so the renderer's next GET fails (watchdog recovery, then hand-back). 400 bad action, 409 `not casting`, or `not supported by this session` (`dropNotify` on a poll-only session) |
| `POST /v1/cast/apply-now` | none | runs `applyProcessingNow()` and awaits it; `{applied, state}`: `applied` is whether `capabilities.applyNow` was true before the call (else the call is a no-op), `state` the same body as `GET /v1/cast/state` |
| `POST /v1/cast/group` | `{action: join\|leave, deviceId}`, `{action: volume, volume}` or `{action: memberVolume, deviceId, volume}` | acts on the casting session; `volume` is 0..1, `deviceId` a non-empty string of at most 256 characters, else 400 `invalid cast group request`; 409 `{error: not casting}` when idle, 409 `{error: <RendererErrorKind name>}` when the speaker refuses; else state after the action |

`advertiseHost` (an IP literal) only sets the address the media server
advertises to the renderer for this clone session, like `advertiseHost` on
`/v1/cast/proxy/session`. Counters: `advances` counts every `RemoteAdvanced`
(GENA, poll or manual), `watchdogRecoveries` every recovery attempt,
`polls` every renderer poll, `notifies` every received NOTIFY (dropped ones
included), `wrongPeerDrops` the media server's peer-check drops.
`coordinatorChanges` counts how often a Sonos session moved to another coordinator
and `topologyPolls` the session's topology reads (both 0 off Sonos). A clone build
also lets discovery list loopback Sonos rooms (`castAllowsLoopbackSonos`: both
`NAVIS_SYNC_DIAGNOSTICS` and mode `clone`), which the emulator needs; release and
primary builds refuse them.
`POST /v1/playback/recovery-fixture` finds the handler behind the desktop
MPRIS/SMTC wrappers (`navisAudioHandlerOf`), so it no longer answers 503 there.

## Custom Cast receiver

`receiver/` is a thin Google Cast Web Receiver: the stock CAF `<cast-media-player>`
styled with Navis colours, plus one custom namespace, `urn:x-cast:com.porthorion.navis`
(JSON). The phone resolves radio now-playing (ICY plus AzuraCast, art policy applied)
and pushes `{v:1, type:'NOW_PLAYING', contentId, title, artist, imageUrl}`; the
receiver applies it only when `v` is 1 and `contentId` equals the playing item's, then
calls `setMediaInformation(mi, true)` so the TV and every sender see the new title.
Anything else (other `v`, other `type`, mismatched `contentId`, junk) is ignored, and a
null `imageUrl` keeps the current art. The page holds no state and never polls.

The logic is `applyNowPlaying` in `receiver/receiver.js`, tested without a browser or
npm dependencies: `node --test receiver/` (also a step of the CI `tooling` job).

Hosting: `https://downloads.porthorion.com/navis/cast-receiver/index.html` on the R2
`downloads` bucket, both files `Cache-Control: no-cache`. The URL never changes, so
the receiver must stay backward compatible: add fields freely, make a breaking change
a new `type`. Publish with `tool/publish_cast_receiver.sh` (`--dry-run` prints the
PUTs); it needs the `R2_*` settings from `tool/release.env`, like `r2_publish.sh`, and
runs by hand, not on merge. The Cast application is registered in the Google Cast SDK
Developer Console as a Custom Receiver pointing at that URL.
