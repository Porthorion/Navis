import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/features/casting/data/cast_wifi_lock_keep_alive.dart';
import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/constants.dart';

/// All cast UI is hidden unless the build sets `--dart-define=NAVIS_CASTING=true`.
final castingEnabledProvider = Provider<bool>(
  (ref) => AppConstants.castingEnabled,
);

/// One fake backs the controller and settings store until the real
/// implementations override them.
final _fakeCastProvider = Provider<FakeCastController>((ref) {
  final fake = FakeCastController();
  ref.onDispose(fake.dispose);
  return fake;
});

final castControllerProvider = Provider<CastController>(
  (ref) => ref.watch(_fakeCastProvider),
);

/// The `cast_devices` table when casting is enabled, else the fake (no
/// database access with the feature off).
final castDeviceSettingsStoreProvider = Provider<CastDeviceSettingsStore>(
  (ref) => ref.watch(castingEnabledProvider)
      ? DriftCastDeviceSettingsStore(ref.watch(navisDatabaseProvider))
      : ref.watch(_fakeCastProvider),
);

/// Standalone: keys follow the signed-in account, need no cast session and
/// are reviewed apart from the controller. Lazy, no I/O until a state is read.
final castApiKeyControllerProvider = Provider<CastApiKeyController>((ref) {
  final controller = NavisCastApiKeyController(
    readServer: () =>
        ref.read(serverConfigRepositoryProvider).getActiveServer(),
    store: ref.watch(castApiKeyStoreProvider),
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
