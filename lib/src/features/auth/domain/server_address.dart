import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_url_validation.dart';
import 'package:navis/src/utils/connectivity.dart';

/// Which of a server's two addresses is meant: the one used at home or the
/// one reachable from outside.
enum ServerAddressRole { internal, external }

/// The role of [ServerConfigModel.url] itself (the other address, when there
/// is one, takes the opposite role).
ServerAddressRole _primaryRole(ServerConfigModel config) =>
    config.alternateIsInternal
    ? ServerAddressRole.external
    : ServerAddressRole.internal;

/// The address [role] resolves to. A config without a second address always
/// resolves to [ServerConfigModel.url], so a role left over from a removed
/// alternate falls back to the primary.
String urlFor(ServerConfigModel config, ServerAddressRole role) =>
    (role == ServerAddressRole.internal
        ? config.internalUrl
        : config.externalUrl) ??
    config.url;

/// The order to try a server's addresses: home first, except on a
/// cellular-only link without a VPN, where the home address cannot answer.
/// Legacy auth (password in the query) never resolves to a remote `http`
/// address; if that leaves nothing, the unfiltered order is kept.
List<ServerAddressRole> addressOrder(
  ServerConfigModel config,
  NetworkType networkType, {
  bool vpn = false,
}) {
  if (config.alternateUrl == null) return [_primaryRole(config)];
  final order = networkType == NetworkType.cellular && !vpn
      ? ServerAddressRole.values.reversed.toList()
      : ServerAddressRole.values.toList();
  if (!config.useLegacyAuth) return order;
  final usable = order
      .where((role) => !isInsecureRemoteHttpUrl(urlFor(config, role)))
      .toList();
  return usable.isEmpty ? order : usable;
}

/// Probe windows per role: a home address answers quickly or not at all;
/// the outside address crosses the internet.
({Duration connect, Duration receive}) probeTimeoutsFor(
  ServerAddressRole role,
) => role == ServerAddressRole.internal
    ? (connect: const Duration(seconds: 2), receive: const Duration(seconds: 3))
    : (
        connect: const Duration(seconds: 5),
        receive: const Duration(seconds: 8),
      );
