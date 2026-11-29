import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';

/// The signed-in server reduced to what builds a transport: its addresses and
/// credentials. Sync progress (capabilities, timestamps) must not tear down
/// the transport, so those fields are cleared and the model's value equality
/// does the deduplication. Null without a session or a readable password.
final serverTransportConfigProvider = Provider<ServerConfigModel?>((ref) {
  return ref.watch(
    serverConfigStateProvider.select((state) {
      final config = state.asData?.value;
      if (config == null || config.password.trim().isEmpty) return null;
      return config.copyWith(
        name: null,
        capabilitiesJson: null,
        lastSynced: null,
        lastFullSyncedAt: null,
      );
    }),
  );
});

/// What makes the active address start over: another account or server, or an
/// edit of either address. Credentials and API version are left out, so a
/// password edit does not move the app off a verified address.
final serverSessionKeyProvider = Provider<String?>((ref) {
  return ref.watch(
    serverTransportConfigProvider.select(
      (config) => config == null
          ? null
          : '${config.url}|${config.username}|${config.alternateUrl}'
                '|${config.alternateIsInternal}',
    ),
  );
});

/// The address the app talks to right now. Runtime state only (nothing is
/// persisted). It starts on the primary address, the one the user signed in
/// with: a LAN address is never trusted before the reachability controller has
/// probed it (see `probeServerAddress`), so [use] is the only way off the
/// primary. It is reseeded when [serverSessionKeyProvider] changes, never on
/// network flips or credential edits.
final activeServerAddressProvider =
    NotifierProvider<ActiveServerAddress, ServerAddressRole>(
      ActiveServerAddress.new,
    );

class ActiveServerAddress extends Notifier<ServerAddressRole> {
  @override
  ServerAddressRole build() {
    ref.watch(serverSessionKeyProvider);
    final config = ref.read(serverTransportConfigProvider);
    return config == null ? ServerAddressRole.internal : primaryRole(config);
  }

  void use(ServerAddressRole role) => state = role;
}
