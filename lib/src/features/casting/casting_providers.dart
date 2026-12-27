import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:flutter/foundation.dart';

import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart'
    show SessionTransition, sessionTransitionProvider;
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/data/android_cast_route.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_discovery.dart';
import 'package:navis/src/features/casting/data/cast_wifi_lock_keep_alive.dart';
import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/data/navidrome_native_client.dart';
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart';
import 'package:navis/src/features/casting/data/render/android_track_renderer.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart'
    show TrackMeta;
import 'package:navis/src/features/casting/data/upnp/upnp_discovery.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// All cast UI is hidden unless the build sets `--dart-define=NAVIS_CASTING=true`.
/// The cover address a cast device gets for [item]. The fragment names a
/// library id and stays in the app.
@visibleForTesting
Uri? castCoverUrl(MediaItem item, SubsonicApiClient? api, {String? apiKey}) {
  final art = item.artUri;
  final id = art == null || art.scheme == 'file' ? null : coverArtIdOf(art);
  if (id == null || id.isEmpty) return null;
  return api
      ?.getCoverArtUrl(id: id, size: 1200, apiKey: apiKey)
      .removeFragment();
}

final castingEnabledProvider = Provider<bool>(
  (ref) => AppConstants.castingEnabled,
);

/// Clone diagnostics builds only (both defines, as in the app settings DAO):
/// the emulated Sonos rooms answer on loopback, which discovery refuses
/// everywhere else.
const castAllowsLoopbackSonos =
    bool.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS') &&
    String.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS_MODE') == 'clone';

/// Clone builds also let mDNS finds on loopback through (a forwarded Cast
/// receiver); everywhere else Cast discovery refuses them.
const castAllowsLoopbackCast = castAllowsLoopbackSonos;

/// One fake backs the controller and settings store until the real
/// implementations override them.
final _fakeCastProvider = Provider<FakeCastController>((ref) {
  final fake = FakeCastController();
  ref.onDispose(fake.dispose);
  return fake;
});

/// Whether the build runs on Android; a test seam for the volume keys.
final castIsAndroidProvider = Provider<bool>((ref) => Platform.isAndroid);

/// Android: while [controller] casts to a renderer with volume control, the
/// player's media session reports remote playback, so the hardware volume
/// keys drive the renderer; otherwise (or off Android) the phone keeps them.
/// A fixed-volume renderer stays local on purpose: dead keys would be worse.
/// With a [route] the same state is published as a system media route (Android
/// 11+), so the output chip shows the renderer's name; it is updated before the
/// session reports remote so the system finds it when it re-matches. Stopping
/// the cast from the system output dialog disconnects it.
/// Call `apply` again when the handler changes, passing the old one so it
/// stops reporting remote.
({void Function([Object? previous]) apply, void Function() dispose})
bindRemoteVolumeKeys(
  CastController controller,
  Object? Function() handler, {
  required bool isAndroid,
  AndroidCastRoute? route,
}) {
  route
    ?..onSet = ((v) => unawaited(controller.setVolume(v / 100)))
    ..onReleased = (() => unawaited(controller.disconnect()));

  void apply([Object? previous]) {
    if (!isAndroid) return;
    if (previous is OutputSwitchingHandler) previous.setRemoteVolume(null);
    final h = handler();
    final s = controller.session;
    final remote =
        h is OutputSwitchingHandler &&
        s.status == CastStatus.casting &&
        s.capabilities.volume;
    final volume = (s.volume * 100).round();
    final device = s.device;
    // An unnamed renderer shows its id: the system rejects an empty route name.
    final name = device == null || device.name.isNotEmpty
        ? device?.name
        : device.id;
    route?.update(remote && name != null ? (name: name, volume: volume) : null);
    if (h is! OutputSwitchingHandler) return;
    h.setRemoteVolume(
      remote
          ? (
              volume: volume,
              onSet: (v) => unawaited(controller.setVolume(v / 100)),
              onAdjust: (d) => unawaited(controller.stepVolume(d)),
            )
          : null,
    );
  }

  final sub = controller.sessionChanges.listen((_) => apply());
  return (
    apply: apply,
    dispose: () {
      unawaited(sub.cancel());
      if (!isAndroid) return;
      route?.update(null);
      final h = handler();
      if (h is OutputSwitchingHandler) h.setRemoteVolume(null);
    },
  );
}

/// The real UPnP controller when casting is enabled, else the fake (no
/// sockets with the feature off). Building it does no I/O: discovery and the
/// renderer are first touched by `startDiscovery`/`connect`.
final castControllerProvider = Provider<CastController>((ref) {
  if (!ref.watch(castingEnabledProvider)) return ref.watch(_fakeCastProvider);
  final io = DartSsdpIo();
  // Created on first use: a headless container has no WidgetsBinding.
  AppLifecycleListener? lifecycle;
  var currentHandler = ref.read(audioHandlerProvider);
  ref.listen(audioHandlerProvider, (_, next) => currentHandler = next);
  // A listened copy as well: the dispose hand-back revokes the session key
  // inside ref.onDispose, where ref.read is not allowed. The key provider
  // reads this one only lazily (`beforeRevokeAll`), so there is no cycle.
  var keys = ref.read(castApiKeyControllerProvider);
  ref.listen(castApiKeyControllerProvider, (_, next) => keys = next);
  late final UpnpCastController controller;
  controller = UpnpCastController(
    onActive: () => lifecycle ??= AppLifecycleListener(
      onStateChange: controller.onLifecycle,
    ),
    discovery: UpnpDiscovery(
      io: io,
      connectivity: () => Connectivity().checkConnectivity(),
      lock: MulticastLock(),
      allowLoopbackSonos: castAllowsLoopbackSonos,
    ),
    castDiscovery: CastDiscovery(
      io: const BonsoirCastMdnsIo(),
      allowLoopback: castAllowsLoopbackCast,
    ),
    store: ref.watch(castDeviceSettingsStoreProvider),
    makeRender: () async => RenderCache.session(
      Directory(p.join((await getApplicationCacheDirectory()).path, 'render')),
      render: Platform.isAndroid ? androidRenderTrack : renderTrack,
    ),
    renderDeadline: Platform.isAndroid
        ? androidRenderDeadline
        : const Duration(seconds: 8),
    host: ref.watch(castMediaServerProvider),
    sonosIo: io,
    openRenderer: (location) async {
      final device = await io.fetchMediaRenderer(location);
      if (device == null) throw StateError('Not a media renderer: $location');
      return RendererClient(device);
    },
    switchOutput: (remote, {position, play}) {
      // Read from a listened copy: the dispose hand-back runs inside
      // ref.onDispose, where ref.read is not allowed.
      final handler = currentHandler;
      if (handler is! OutputSwitchingHandler) {
        throw StateError('The player is not ready');
      }
      return (handler as OutputSwitchingHandler).switchOutput(
        remote,
        position: position,
        play: play,
      );
    },
    mp3Url: (item) =>
        ref.read(subsonicApiProvider)?.streamUrl(id: item.id, format: 'mp3'),
    reacquireLocks: () =>
        ref.read(castSessionKeepAliveProvider).onSessionOpened(),
    releaseLocks: () =>
        ref.read(castSessionKeepAliveProvider).onSessionClosed(),
    isIOS: Platform.isIOS,
    direct: CastDirectAccess(
      serverId: () => ref.read(integrationAccountScopeProvider),
      apiKey: () async {
        final id = ref.read(integrationAccountScopeProvider);
        if (id == null) return null;
        return (await ref.read(castApiKeyStoreProvider).read(id))?.key;
      },
      verifyKey: (key) async {
        final server = await ref
            .read(serverConfigRepositoryProvider)
            .getActiveServer();
        if (server == null) return ApiKeyCheck.unreachable;
        return NavidromeNativeClient().verifyApiKey(Uri.parse(server.url), key);
      },
      markRejected: (id) {
        final keys = ref.read(castApiKeyControllerProvider);
        if (keys is NavisCastApiKeyController) keys.markRejected(id);
      },
      streamUrl: (item, {required mp3, apiKey}) => ref
          .read(subsonicApiProvider)
          ?.streamUrl(id: item.id, format: mp3 ? 'mp3' : null, apiKey: apiKey),
      claimTokenNote: () => ref
          .read(navisDatabaseProvider)
          .appSettingsDao
          .claimCastDirectTokenNote(),
      mintCastKey: () async {
        final id = ref.read(integrationAccountScopeProvider);
        final k = keys;
        // During a sign-out the credentials go and the recorded names are
        // deleted: a key minted now would be neither revoked nor recorded.
        // The cast falls back (stored key or proxy).
        return id == null ||
                k is! NavisCastApiKeyController ||
                ref.read(sessionTransitionProvider) != SessionTransition.idle
            ? null
            : await k.mintSessionKey(id);
      },
      revokeCastKey: (key) async {
        final k = keys;
        if (k is NavisCastApiKeyController) await k.revokeSessionKey(key);
      },
      sweepCastKeys: () async {
        final id = ref.read(integrationAccountScopeProvider);
        final k = keys;
        return id != null &&
            k is NavisCastApiKeyController &&
            await k.sweepSessionKeys(id);
      },
      claimCastKeyNote: () =>
          ref.read(navisDatabaseProvider).appSettingsDao.claimCastKeyNote(),
      coverArtUrl: (item, {apiKey}) =>
          castCoverUrl(item, ref.read(subsonicApiProvider), apiKey: apiKey),
    ),
    artFile: (item) async {
      final handler = currentHandler;
      return handler is OutputSwitchingHandler
          ? (handler as OutputSwitchingHandler).castArt(item)
          : null;
    },
    trackMeta: (item) =>
        libraryTrackMeta(ref.read(navisDatabaseProvider).libraryDao, item),
    radioNow: () =>
        ref.read(audioHandlerProvider)?.snapshot.isRadioMode ?? false,
    // The merged radio title/artist/art the phone already shows (ICY and
    // AzuraCast, art policy-checked): the Navis receiver is told the same.
    radioNowPlaying: () async* {
      final handler = ref.read(audioHandlerProvider);
      if (handler == null) return;
      yield* handler.mediaItemStream;
    },
    radioArt: (item) async {
      final path = await ref
          .read(guardedSystemArtworkLoaderProvider)
          .fetch(item);
      return path == null ? null : File(path);
    },
    radioMode: () async* {
      final handler = ref.read(audioHandlerProvider);
      if (handler == null) return;
      // The snapshot stream does not replay: the current value first.
      yield handler.snapshot.isRadioMode;
      yield* handler.snapshotStream
          .map((snapshot) => snapshot.isRadioMode)
          .distinct();
    },
  );
  final isAndroid = ref.read(castIsAndroidProvider);
  final route = isAndroid ? AndroidCastRoute() : null;
  final volumeKeys = bindRemoteVolumeKeys(
    controller,
    () => currentHandler,
    isAndroid: isAndroid,
    route: route,
  );
  ref.listen(audioHandlerProvider, (prev, _) => volumeKeys.apply(prev));
  ref.onDispose(() {
    volumeKeys.dispose();
    route?.dispose();
    lifecycle?.dispose();
    controller.dispose();
  });
  return controller;
});

/// The `cast_devices` table when casting is enabled, else the fake (no
/// database access with the feature off).
final castDeviceSettingsStoreProvider = Provider<CastDeviceSettingsStore>(
  (ref) => ref.watch(castingEnabledProvider)
      ? DriftCastDeviceSettingsStore(ref.watch(navisDatabaseProvider))
      : ref.watch(_fakeCastProvider),
);

/// Standalone: keys follow the signed-in account, need no cast session and
/// are reviewed apart from the controller. Lazy, no I/O until a state is read.
// Typed explicitly: `beforeRevokeAll` reads `castControllerProvider`, which
// reads this one (an inferred type would be circular).
final Provider<CastApiKeyController>
castApiKeyControllerProvider = Provider<CastApiKeyController>((ref) {
  final controller = NavisCastApiKeyController(
    readServer: () =>
        ref.read(serverConfigRepositoryProvider).getActiveServer(),
    store: ref.watch(castApiKeyStoreProvider),
    // Read lazily (no provider cycle): a live Cast session is handed back, and
    // so revokes its own key, before every key is deleted.
    beforeRevokeAll: () async {
      final cast = ref.read(castControllerProvider);
      if (cast.session.device?.kind == CastDeviceKind.cast) {
        await cast.disconnect();
      }
    },
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// Synchronous mirror of the controller's session.
class CastSessionNotifier extends Notifier<CastSessionState> {
  @override
  CastSessionState build() {
    final controller = ref.watch(castControllerProvider);
    final sub = controller.sessionChanges.listen((s) => state = s);
    ref.onDispose(() => unawaited(sub.cancel()));
    return controller.session;
  }
}

final castSessionProvider =
    NotifierProvider<CastSessionNotifier, CastSessionState>(
      CastSessionNotifier.new,
    );

/// Synchronous mirror of the controller's discovery state.
class CastDiscoveryNotifier extends Notifier<CastDiscoveryState> {
  @override
  CastDiscoveryState build() {
    final controller = ref.watch(castControllerProvider);
    final sub = controller.discoveryChanges.listen((d) => state = d);
    ref.onDispose(() => unawaited(sub.cancel()));
    return controller.discovery;
  }
}

final castDiscoveryProvider =
    NotifierProvider<CastDiscoveryNotifier, CastDiscoveryState>(
      CastDiscoveryNotifier.new,
    );

final castNoticesProvider = StreamProvider<CastNotice>(
  (ref) => ref.watch(castControllerProvider).notices,
);

/// The keep-alive hook of an open cast session: the Android Wi-Fi lock.
final castSessionKeepAliveProvider = Provider<CastSessionKeepAlive>(
  (ref) => CastWifiLockKeepAlive(),
);

/// The local address the OS routes to a renderer; tests override it.
final castRouteResolverProvider =
    Provider<Future<InternetAddress> Function(InternetAddress, int)>(
      (ref) => castRoutedAddress,
    );

/// The one LAN media server session. Closed when the provider is disposed,
/// when the account or server changes (sign-out closes it explicitly, see
/// `SessionLifecycleService`) and when a network change moves the route to the
/// renderer.
final castMediaServerProvider = Provider<CastMediaServerHost>((ref) {
  final host = CastMediaServerHost(
    keepAlive: ref.watch(castSessionKeepAliveProvider),
    routeTo: ref.watch(castRouteResolverProvider),
    // `.value` keeps the previous config while it reloads, unlike the scope.
    isSignedIn: () => ref.read(serverConfigStateProvider).value != null,
  );
  // Null is also a config reload (AsyncLoading/AsyncError while signed in), so
  // it is ignored: sign-out closes explicitly, a switch is a new non-null scope.
  String? lastScope = ref.read(integrationAccountScopeProvider);
  ref.listen(integrationAccountScopeProvider, (_, next) {
    if (next == null) return;
    if (lastScope != null && next != lastScope) unawaited(host.close());
    lastScope = next;
  });
  ref.listen(connectivityProvider, (_, _) {
    unawaited(host.onConnectivityChanged());
  });
  ref.onDispose(() => unawaited(host.close()));
  return host;
});

/// The devices listed under Cast Devices in Playback settings, newest first.
final castKnownDevicesProvider = StreamProvider<List<CastDevice>>(
  (ref) => ref.watch(castDeviceSettingsStoreProvider).watchKnownDevices(),
);

/// What the library knows of [item]'s song beyond title/artist/album, for the
/// cast receiver's metadata. Null for a song it has no row for (an external
/// track, or a re-id'd song whose queue id is stale); an album row that is
/// missing only drops the album fields. Zero or negative numbers and an empty
/// artist are "unknown"; only the first genre is kept, trimmed (blank: unknown).
Future<TrackMeta?> libraryTrackMeta(LibraryDao dao, MediaItem item) async {
  final song = await dao.getSongById(item.id);
  if (song == null) return null;
  final albumId = song.albumId;
  final album = albumId == null ? null : await dao.getAlbumById(albumId);
  final genre = song.genres?.firstOrNull?.trim();
  int? positive(int? n) => n == null || n <= 0 ? null : n;
  final artist = album?.artistName;
  return (
    albumArtist: artist == null || artist.isEmpty ? null : artist,
    track: positive(song.track),
    disc: positive(song.discNumber),
    year: positive(album?.year),
    genre: genre == null || genre.isEmpty ? null : genre,
  );
}
