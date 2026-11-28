import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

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
/// persisted), seeded from [addressOrder] when the session or its addresses
/// change; the reachability controller moves it afterwards. It deliberately
/// reads the network type instead of watching it, so a connectivity flip does
/// not reseed it.
final activeServerAddressProvider =
    NotifierProvider<ActiveServerAddress, ServerAddressRole>(
      ActiveServerAddress.new,
    );

class ActiveServerAddress extends Notifier<ServerAddressRole> {
  @override
  ServerAddressRole build() {
    final config = ref.watch(serverTransportConfigProvider);
    if (config == null) return ServerAddressRole.internal;
    final networkType = ref.read(networkTypeProvider);
    // A VPN only matters on a cellular link (see addressOrder), so the
    // platform connectivity stream is not touched otherwise.
    final vpn =
        networkType == NetworkType.cellular &&
        (ref
                .read(connectivityProvider)
                .asData
                ?.value
                .contains(ConnectivityResult.vpn) ??
            false);
    return addressOrder(config, networkType, vpn: vpn).first;
  }

  void use(ServerAddressRole role) => state = role;
}
