import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/player/data/recommendation_service.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/song_id_utils.dart';

/// Whether Server Mix can start from `seedSongId`.
///
/// A server-addressable id always can. A remote (`ext-`) id can only when
/// `getSong` maps it to a library copy, the same lookup the recommendation
/// service makes before it asks the server for similar songs. Not known yet,
/// no server and a failed lookup all read as unavailable.
final serverMixSeedAvailableProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, seedSongId) async {
      if (isServerAddressableSongId(seedSongId)) {
        return true;
      }
      final source = ref.watch(sourceForProvider)(seedSongId);
      if (source == null) {
        return false;
      }
      final service = ref.read(recommendationServiceProvider);
      return await service.libraryCopyId(source.api, source.rawId) != null;
    });

/// The synchronous form widgets gate the control on.
bool serverMixSeedAvailable(WidgetRef ref, String seedSongId) =>
    ref.watch(serverMixSeedAvailableProvider(seedSongId)).asData?.value ??
    isServerAddressableSongId(seedSongId);

/// The same answer for code outside a widget.
Future<bool> readServerMixSeedAvailable(
  ProviderContainer container,
  String seedSongId,
) async {
  final subscription = container.listen(
    serverMixSeedAvailableProvider(seedSongId).future,
    (_, _) {},
  );
  try {
    return await subscription.read();
  } on Object {
    return false;
  } finally {
    subscription.close();
  }
}
