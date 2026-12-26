import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart' show isDesktopRuntime;

final autoDownloadStarredDispatchControllerProvider =
    NotifierProvider.autoDispose<AutoDownloadStarredDispatchController, int>(
      AutoDownloadStarredDispatchController.new,
    );

class AutoDownloadStarredDispatchController extends Notifier<int> {
  bool _wasEligible = false;
  bool _isDispatching = false;

  @override
  int build() {
    ref.listen<ServerReachabilityState>(
      serverReachabilityControllerProvider,
      (_, _) => unawaited(_triggerIfEligible()),
    );
    ref.listen<AsyncValue<ServerConfigModel?>>(
      serverConfigStateProvider,
      (_, _) => unawaited(_triggerIfEligible()),
    );
    ref.listen<NetworkType>(
      networkTypeProvider,
      (_, _) => unawaited(_triggerIfEligible()),
    );
    ref.listen<bool>(
      wifiOnlyDownloadsProvider,
      (_, _) => unawaited(_triggerIfEligible()),
    );
    ref.listen<bool>(
      autoDownloadStarredOnWifiProvider,
      (_, _) => unawaited(_triggerIfEligible()),
    );

    unawaited(Future<void>.microtask(_triggerIfEligible));
    return 0;
  }

  Future<void> _triggerIfEligible() async {
    final hasSession =
        ref.read(serverConfigStateProvider).asData?.value != null;
    final reachability = ref.read(serverReachabilityControllerProvider);
    final networkType = ref.read(networkTypeProvider);
    final wifiOnlyDownloads = ref.read(wifiOnlyDownloadsProvider);
    final autoDownloadEnabled = ref.read(autoDownloadStarredOnWifiProvider);
    final downloadsAllowedOnCurrentNetwork =
        reachability.status == ServerReachabilityStatus.online &&
        networkType != NetworkType.offline &&
        (isDesktopRuntime ||
            !wifiOnlyDownloads ||
            networkType == NetworkType.wifi);
    final eligible =
        hasSession && autoDownloadEnabled && downloadsAllowedOnCurrentNetwork;

    if (!eligible) {
      _wasEligible = false;
      return;
    }
    if (_wasEligible || _isDispatching) {
      return;
    }

    _wasEligible = true;
    _isDispatching = true;
    try {
      final db = ref.read(navisDatabaseProvider);
      final service = ref.read(downloadServiceProvider);
      final settings =
          ref.read(appSettingsProvider).asData?.value ??
          const AppSettingsModel.defaults();
      final useMobileQuality = networkType == NetworkType.cellular;
      // Off mobile data, a saved download quality applies; "ask" keeps the
      // original files, since nobody is there to ask.
      final saved = useMobileQuality
          ? null
          : (await db.appSettingsDao.getDownloadQualityPreference())
                .savedChoice;
      final quality = useMobileQuality
          ? settings.cellularMaxBitRate?.toString()
          : saved?.quality;
      final format = useMobileQuality ? settings.cellularFormat : saved?.format;
      final likedAlbums = await db.libraryDao.getLikedAlbums();
      final likedSongs = await db.libraryDao.getAllStarredSongs();

      // Batch enqueue: each call is one bulk insert, so the queue stream
      // emits once per call, not once per song. The flag stays set until
      // every call finishes, so a network flip cannot dispatch again midway.
      for (final album in likedAlbums) {
        await service.enqueueAlbum(
          album.id,
          quality: quality,
          format: format,
          skipDownloaded: true,
        );
      }
      await service.enqueueSongs(
        [for (final song in likedSongs) song.id],
        quality: quality,
        format: format,
        skipDownloaded: true,
      );
    } finally {
      _isDispatching = false;
    }
  }
}
