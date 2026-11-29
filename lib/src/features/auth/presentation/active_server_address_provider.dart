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

/// The address the app talks to right now. Runtime state only (nothing is
/// persisted). It starts on the primary address, the one the user signed in
/// with: a LAN address is never trusted before the reachability controller has
/// probed it (see `probeServerAddress`), so [use] is the only way off the
/// primary. It is reseeded when the session or its addresses change.
final activeServerAddressProvider =
    NotifierProvider<ActiveServerAddress, ServerAddressRole>(
      ActiveServerAddress.new,
    );

class ActiveServerAddress extends Notifier<ServerAddressRole> {
  @override
  ServerAddressRole build() {
    final config = ref.watch(serverTransportConfigProvider);
    return config == null ? ServerAddressRole.internal : primaryRole(config);
  }

  void use(ServerAddressRole role) => state = role;
}
